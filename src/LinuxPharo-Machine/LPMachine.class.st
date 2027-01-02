"
I am a machine with tasks, interrupts, a clock, a timer, an idle state and a way to stop: what a kernel asks of the image it runs in, beyond memory and calls (which my superclass gives).

The kernel declares these services as C functions without a body. A call of pharo_host_x(a, b) arrives here as the message fn_pharo_host_x:_:. The C side of the contract, with what each function promises, is checks/small-kernel/host.h.

	machine := (L2PModuleCompiler new machineSuperclass: LPMachine; compile: module) new.
	machine run: 'start_kernel'

run: answers what the kernel halted with, or nil when the function returned. When a task stops with an error, run: signals an LPMachineError in the caller.

Tasks. A task is a Process and a Semaphore (LPTask). Exactly one task's process runs; the others wait on their semaphores, so the image's scheduler never chooses between tasks. A switch signals the next task's semaphore and waits on its own. All tasks run at taskPriority, above the image's user interface and background processes, so that those run only while the kernel idles. A task that was released is not terminated: nothing refers to its process any more, and the garbage collector takes it.

Interrupts. interruptFlag is 1 while they are enabled; pending is a bit mask. A device is a process above taskPriority that sends raiseInterrupt:. By default the handler runs where the kernel enables interrupts again (fn_pharo_host_irq_restore:), in the task's own process: only one process ever touches the kernel's state. With preemptive: true, a device process calls the handler itself when interrupts are enabled; the task is then stopped at a backward jump or a call, as by an interrupt on a real machine, and the handler must not switch tasks.

User code. A task that runs a program tells me so with userCode:, and that it is back in the kernel with userCode: nil. A program does not enable interrupts, so for such a task a device does more than mark the interrupt: it puts a call on top of the task's process, which the VM has stopped at a backward jump or where a method starts. The task then sends interruptedInUserCode to the program, in its own process and on top of whatever the program was doing, and goes on afterwards as if nothing had happened. That method enters the kernel, which takes the interrupt and may switch tasks. A process that waits is never given such a call; a wait would end early. When the call cannot be put, the clock process tries again every two milliseconds.

Changing pending is a read and a write. Both happen in one method with only primitive sends between them, and the VM switches processes only where a method is entered or at a backward jump, so neither side can lose the other's change. There are two such methods and nothing else writes pending while the machine runs: raisePending: adds interrupts, takePending: takes some away and answers which of them there were. Whoever needs something between the read and the write, a question to somebody else or a wait, asks first and then sends one of the two. On a machine with more than one processor these two are where an indivisible instruction goes.

Time. The clock counts from start, never goes back, and leaves out the time during which the image was saved and closed. The timer is one process, the clock process, that sleeps until the deadline and raises interrupt 0.
"
Class {
	#name : 'LPMachine',
	#superclass : 'L2PMachine',
	#instVars : [
		'interruptFlag',
		'pending',
		'idling',
		'idleSemaphore',
		'tasks',
		'current',
		'taskPriority',
		'clockPriority',
		'clockProcess',
		'timerDeadline',
		'timerWakeAt',
		'timerSemaphore',
		'clockOffset',
		'lastClock',
		'closedAt',
		'done',
		'outcome',
		'failure',
		'stopped',
		'entry',
		'restartCount',
		'preemptive',
		'inDeviceProcess',
		'raisedAt',
		'latencies'
	],
	#classVars : [
		'Running'
	],
	#category : 'LinuxPharo-Machine',
	#package : 'LinuxPharo-Machine'
}

{ #category : 'class initialization' }
LPMachine class >> initialize [
	"Hear about the image being saved and opened, for the machines that are running."

	Running := WeakSet new.
	SessionManager default registerUserClassNamed: self name
]

{ #category : 'system startup' }
LPMachine class >> running [

	^ Running ifNil: [ Running := WeakSet new ]
]

{ #category : 'system startup' }
LPMachine class >> shutDown: quitting [

	self running do: [ :each | each imageClosing ]
]

{ #category : 'system startup' }
LPMachine class >> startUp: resuming [

	self running do: [ :each | each imageOpened ]
]

{ #category : 'time' }
LPMachine >> clockLoop [
	"The clock process: sleep until the timer's deadline, raise the timer interrupt, and
	look again whenever the deadline was moved to an earlier time. While user code owes an
	interrupt that could not be brought to it, look again after two milliseconds at most."

	[
	| now deadline |
	now := self microseconds.
	deadline := timerDeadline.
	(deadline notNil and: [ now >= deadline ])
		ifTrue: [
			timerDeadline := nil.
			self raiseInterrupt: self timerInterrupt ]
		ifFalse: [
			self interruptUserCode ifFalse: [ deadline := deadline ifNil: [ now + 2000 ] ifNotNil: [ deadline min: now + 2000 ] ].
			timerWakeAt := deadline.
			deadline
				ifNil: [ timerSemaphore wait ]
				ifNotNil: [ (LPMicrosecondTimeout new setMicroseconds: deadline - now forSemaphore: timerSemaphore) wait ] ] ] repeat
]

{ #category : 'accessing' }
LPMachine >> clockPriority [

	^ clockPriority
]

{ #category : 'accessing' }
LPMachine >> clockPriority: anInteger [
	"The priority of the clock process and of anything else that raises interrupts. Above taskPriority."

	clockPriority := anInteger
]

{ #category : 'interrupts' }
LPMachine >> deliverInterrupts [
	"Call the kernel's handler for each pending interrupt, the lowest number first, with
	interrupts disabled; then enable them. The last two steps of the outer loop have no
	place between them where another process can run, so an interrupt raised after the
	last look is either seen here or finds interrupts enabled."

	[
	[ pending ~~ 0 ] whileTrue: [
		| irq mask |
		interruptFlag := 0.
		irq := pending lowBit - 1.
		mask := 1 bitShift: irq.
		self takePending: mask.
		latencies ifNotNil: [ latencies add: self primMicroseconds - (raisedAt at: irq + 1) ].
		self fn_pharo_do_irq: irq ].
	interruptFlag := 1.
	pending ~~ 0 ] whileTrue
]

{ #category : 'host - time' }
LPMachine >> fn_pharo_host_clock_ns [
	"unsigned long long pharo_host_clock_ns(void)"

	^ self microseconds * 1000
]

{ #category : 'host - time' }
LPMachine >> fn_pharo_host_date_ns [
	"unsigned long long pharo_host_date_ns(void). The primitive counts from 1901, the kernel from 1970."

	^ self primMicroseconds - 2177452800000000 * 1000
]

{ #category : 'host - stopping' }
LPMachine >> fn_pharo_host_halt: aCode [
	"void pharo_host_halt(int code)"

	self stopWith: aCode
]

{ #category : 'host - idle' }
LPMachine >> fn_pharo_host_idle [
	"void pharo_host_idle(void). Between the look at pending and the wait there is no place
	where another process can run; and a signal that comes too early is kept by the semaphore."

	idling := true.
	[ pending == 0 ] whileTrue: [ idleSemaphore wait ].
	idling := false
]

{ #category : 'host - interrupts' }
LPMachine >> fn_pharo_host_irq_flags [
	"unsigned long pharo_host_irq_flags(void)"

	^ interruptFlag
]

{ #category : 'host - interrupts' }
LPMachine >> fn_pharo_host_irq_pending [
	"unsigned long pharo_host_irq_pending(void), for a kernel that keeps the flag itself"

	^ pending
]

{ #category : 'host - interrupts' }
LPMachine >> fn_pharo_host_irq_raise: anInterrupt [
	"void pharo_host_irq_raise(unsigned int irq), from a task: delivered at once when interrupts are enabled."

	self markPending: anInterrupt.
	interruptFlag ~~ 0 ifTrue: [ self deliverInterrupts ]
]

{ #category : 'host - interrupts' }
LPMachine >> fn_pharo_host_irq_restore: aFlag [
	"void pharo_host_irq_restore(unsigned long flags)"

	interruptFlag := aFlag.
	(pending ~~ 0 and: [ aFlag ~~ 0 ]) ifTrue: [ self deliverInterrupts ]
]

{ #category : 'host - interrupts' }
LPMachine >> fn_pharo_host_irq_save [
	"unsigned long pharo_host_irq_save(void)"

	| flag |
	flag := interruptFlag.
	interruptFlag := 0.
	^ flag
]

{ #category : 'host - interrupts' }
LPMachine >> fn_pharo_host_irq_take [
	"unsigned long pharo_host_irq_take(void), for a kernel that keeps the flag itself"

	^ self takePending: -1
]

{ #category : 'host - stopping' }
LPMachine >> fn_pharo_host_panic: anAddress [
	"void pharo_host_panic(const char *message)"

	| end |
	end := memory indexOf: 0 startingAt: anAddress + 1.
	^ LPKernelPanic new signal: (memory copyFrom: anAddress + 1 to: end - 1) asString
]

{ #category : 'host - stopping' }
LPMachine >> fn_pharo_host_restart [
	"void pharo_host_restart(void): the memory as it was at the start, and the entry function again.
	A machine class of a newer llvm2pharo keeps only the part of the memory that holds
	variables and restores it itself; an older one keeps all of it."

	restartCount := restartCount + 1.
	self stopProcesses.
	(self class respondsTo: #restore:)
		ifTrue: [ self class restore: memory ]
		ifFalse: [ memory replaceFrom: 1 to: memory size with: self class initialMemory startingAt: 1 ].
	stackPointer := memory size.
	self startProcesses.
	Processor activeProcess terminate
]

{ #category : 'host - tasks' }
LPMachine >> fn_pharo_host_task_create: aFunctionNumber _: anArgument _: aStackTop [
	"unsigned long pharo_host_task_create(void (*entry)(void *), void *arg, unsigned long stack_top)"

	| task |
	task := self newTask.
	task stackTop: aStackTop.
	self startTask: task doing: [
		self perform: (functionTable at: aFunctionNumber) with: anArgument.
		self error: 'The entry function of ' , task printString , ' returned' ].
	^ task handle
]

{ #category : 'host - tasks' }
LPMachine >> fn_pharo_host_task_free: aHandle [
	"void pharo_host_task_free(unsigned long handle). Its process waits on a semaphore that
	nothing signals any more; the garbage collector takes both."

	tasks at: aHandle + 1 put: nil
]

{ #category : 'host - tasks' }
LPMachine >> fn_pharo_host_task_switch: aPreviousHandle _: aNextHandle [
	"void pharo_host_task_switch(unsigned long prev, unsigned long next). When a device
	process runs between the signal and the wait, the next task may start before this one
	waits; from the signal on, this one touches nothing until it is switched to again."

	| me |
	inDeviceProcess ifTrue: [ ^ self error: 'An interrupt handler that runs in a device process cannot switch tasks' ].
	me := tasks at: aPreviousHandle + 1.
	me stackPointer: stackPointer.
	(tasks at: aNextHandle + 1) semaphore signal.
	me semaphore wait.
	current := me.
	stackPointer := me stackPointer
]

{ #category : 'host - time' }
LPMachine >> fn_pharo_host_timer_arm: aNumberOfNanoseconds [
	"void pharo_host_timer_arm(unsigned long long ns_from_now). The clock process is woken
	only when it would otherwise sleep past the new deadline."

	| deadline |
	deadline := self microseconds + (aNumberOfNanoseconds + 999 // 1000).
	timerDeadline := deadline.
	(timerWakeAt isNil or: [ deadline < timerWakeAt ]) ifTrue: [ timerSemaphore signal ]
]

{ #category : 'host - time' }
LPMachine >> fn_pharo_host_timer_cancel [
	"void pharo_host_timer_cancel(void)"

	timerDeadline := nil
]

{ #category : 'system startup' }
LPMachine >> imageClosing [
	"The image is about to be saved."

	closedAt := self primMicroseconds
]

{ #category : 'system startup' }
LPMachine >> imageOpened [
	"The image was saved, and maybe closed and opened again. The clock leaves that time out."

	closedAt ifNil: [ ^ self ].
	clockOffset := clockOffset + (self primMicroseconds - closedAt).
	closedAt := nil.
	timerSemaphore signal
]

{ #category : 'initialization' }
LPMachine >> initialize [

	super initialize.
	taskPriority := 65.
	clockPriority := 75.
	interruptFlag := 0.
	pending := 0.
	idling := false.
	preemptive := false.
	inDeviceProcess := false.
	restartCount := 0.
	stopped := true
]

{ #category : 'accessing' }
LPMachine >> interruptLatencies [
	"Microseconds from each raiseInterrupt: to the call of its handler, when recordInterruptLatencies was sent."

	^ latencies
]

{ #category : 'testing' }
LPMachine >> isRunning [

	^ stopped not
]

{ #category : 'user code' }
LPMachine >> interruptUserCode [
	"From a process above the tasks. When an interrupt is pending and the current task runs
	user code, put a call on top of its process that brings the interrupt into the kernel.
	Answer false when that was to be done and could not be, because the process is not
	standing where the VM preempted it: it waits for something, and a call put on top of a
	wait ends the wait.

	Two devices may be here at once: they have one priority, and the VM's own timer process,
	which has a higher one, moves the one it interrupts behind the other. Only one of them
	gets the user code from takeUserCode, so only one puts a call."

	| task program process |
	(pending ~~ 0 and: [ interruptFlag ~~ 0 ]) ifFalse: [ ^ true ].
	task := current.
	task ifNil: [ ^ true ].
	program := task takeUserCode.
	program ifNil: [ ^ true ].
	process := task process.
	process suspendingList == (Processor waitingProcessesAt: process priority) ifFalse: [
		task userCode: program.
		^ false ].
	process suspend.
	process suspendedContext: (Context
			 sender: process suspendedContext
			 receiver: self
			 method: LPMachine >> #interruptedUserCode:in:
			 arguments: {
					 program.
					 task }).
	process resume.
	^ true
]

{ #category : 'user code' }
LPMachine >> interruptedUserCode: aProgram in: aTask [
	"The call that interruptUserCode puts on top of a task's process. The context below
	was preempted and expects no value, so this one must not return to it: a helper puts
	the context below back as the one the process goes on with, the way
	Process>>signalException: ends. The task runs user code again from that moment.

	Which context is below is asked after the program's method has returned, not before:
	a signal handler that ran in there may have called vfork, and the child continues in
	a copy of these calls, in another process. It has to go on in its own copy of the
	context below, and in its own task."

	| interrupted process task |
	aProgram interruptedInUserCode.
	interrupted := thisContext sender.
	task := current.
	process := Processor activeProcess.
	[
	process suspend.
	process suspendedContext: interrupted.
	task userCode: aProgram.
	process resume ] forkAt: clockPriority.
	Semaphore new wait
]

{ #category : 'interrupts' }
LPMachine >> raisePending: aMask [
	"The interrupts of aMask are pending from now on. One of the two places where pending
	is written while the machine runs: the read and the write have only a primitive
	between them, so no other process runs in between."

	pending := pending bitOr: aMask
]

{ #category : 'interrupts' }
LPMachine >> takePending: aMask [
	"The interrupts of aMask are no longer pending; answer those of them that were. The
	other of the two places where pending is written while the machine runs; -1 takes
	all. Nothing but primitives between the read and the write."

	| taken |
	taken := pending bitAnd: aMask.
	pending := pending - taken.
	^ taken
]

{ #category : 'interrupts' }
LPMachine >> markPending: anInterrupt [

	self raisePending: (1 bitShift: anInterrupt).
	latencies ifNotNil: [ raisedAt at: anInterrupt + 1 put: self primMicroseconds ]
]

{ #category : 'time' }
LPMachine >> microseconds [
	"Microseconds since start. Never less than the last answer, whatever the host's clock does."

	| now |
	now := self primMicroseconds - clockOffset.
	now < lastClock ifTrue: [ ^ lastClock ].
	^ lastClock := now
]

{ #category : 'tasks' }
LPMachine >> newTask [
	"A task with the lowest free handle. Handles are indexes into tasks, counted from 0."

	| index task |
	index := tasks indexOf: nil.
	index = 0 ifTrue: [
		index := tasks size + 1.
		tasks := tasks , (Array new: tasks size) ].
	task := LPTask new.
	task handle: index - 1.
	tasks at: index put: task.
	^ task
]

{ #category : 'accessing' }
LPMachine >> preemptive: aBoolean [
	"true: a device process calls the handler itself when interrupts are enabled, so an
	interrupt arrives at the task's next backward jump or call. false (the default): the
	handler runs where the kernel enables interrupts again."

	preemptive := aBoolean
]

{ #category : 'time' }
LPMachine >> primMicroseconds [
	"The host's clock: microseconds in UTC."

	<primitive: 240>
	^ self primitiveFailed
]

{ #category : 'interrupts' }
LPMachine >> raiseInterrupt: anInterrupt [
	"From a device: a process above taskPriority. Not for tasks, which call pharo_host_irq_raise."

	stopped ifTrue: [ ^ self ].
	self markPending: anInterrupt.
	(preemptive and: [ interruptFlag ~~ 0 ]) ifTrue: [
		inDeviceProcess := true.
		self deliverInterrupts.
		inDeviceProcess := false ].
	idling ifTrue: [ idleSemaphore signal ].
	self interruptUserCode ifFalse: [ timerSemaphore signal ]
]

{ #category : 'accessing' }
LPMachine >> recordInterruptLatencies [

	raisedAt := Array new: 32 withAll: 0.
	latencies := OrderedCollection new
]

{ #category : 'accessing' }
LPMachine >> restartCount [

	^ restartCount
]

{ #category : 'running' }
LPMachine >> run: aFunctionName [

	^ self run: aFunctionName withArguments: #(  )
]

{ #category : 'running' }
LPMachine >> run: aFunctionName withArguments: anArray [
	"Call the function in task 0 and wait until the machine stops. Answer what it halted
	with, or nil when the function returned."

	self start: aFunctionName withArguments: anArray.
	^ self wait
]

{ #category : 'tasks' }
LPMachine >> runTask: aTask doing: aBlock [
	"The bottom of a task's process. An LPTaskUnwind drops the C calls made so far and
	puts its block in their place; an error is for errorIn:is:."

	| block |
	block := aBlock.
	[
	[
	current := aTask.
	stackPointer := aTask stackTop.
	block := [
	         block value.
	         nil ]
		         on: LPTaskUnwind
		         do: [ :unwind | unwind return: unwind block ].
	block notNil ] whileTrue ]
		on: Error
		do: [ :error | self errorIn: aTask is: error ]
]

{ #category : 'running' }
LPMachine >> start: aFunctionName withArguments: anArray [
	"Start the machine without waiting for it: the function runs in task 0."

	stopped ifFalse: [ ^ self error: 'This machine is running' ].
	entry := [ self call: aFunctionName withArguments: anArray ].
	done := Semaphore new.
	outcome := failure := nil.
	clockOffset := self primMicroseconds.
	lastClock := 0.
	closedAt := nil.
	self class running add: self.
	self startProcesses
]

{ #category : 'running' }
LPMachine >> startProcesses [
	"The state a machine starts in: interrupts disabled, nothing pending, task 0 alone."

	| task |
	interruptFlag := 0.
	pending := 0.
	idling := false.
	idleSemaphore := Semaphore new.
	tasks := Array new: 16.
	timerDeadline := timerWakeAt := nil.
	timerSemaphore := Semaphore new.
	stopped := false.
	clockProcess := [
	                [ self clockLoop ]
		                on: Error
		                do: [ :error | self failedWith: error inTask: (current ifNotNil: [ :task | task handle ]) ] ] newProcess.
	clockProcess
		priority: clockPriority;
		name: 'linux clock';
		resume.
	task := self newTask.
	task stackTop: stackPointer.
	self startTask: task doing: [
		entry value.
		self stopWith: nil ].
	task semaphore signal
]

{ #category : 'tasks' }
LPMachine >> startTask: aTask doing: aBlock [
	"A process that does nothing until the task is switched to for the first time."

	| process |
	process := [
	           aTask semaphore wait.
	           self runTask: aTask doing: aBlock ] newProcess.
	process
		priority: taskPriority;
		name: 'linux ' , aTask printString.
	aTask process: process.
	process resume
]

{ #category : 'running' }
LPMachine >> stop [
	"Stop the machine from outside, whatever it is doing. Whoever waits for it gets nil."

	| processes |
	stopped ifTrue: [ ^ self ].
	processes := tasks select: [ :each | each notNil ] thenCollect: [ :each | each process ].
	outcome := nil.
	self stopProcesses.
	processes do: [ :each | each terminate ].
	self class running remove: self ifAbsent: [  ].
	done signal
]

{ #category : 'running' }
LPMachine >> stopProcesses [
	"No task and no interrupt runs after this, except the process that is running now."

	stopped := true.
	(clockProcess notNil and: [ clockProcess ~~ Processor activeProcess ]) ifTrue: [ clockProcess terminate ].
	clockProcess := nil.
	tasks := Array new: 16.
	current := nil.
	pending := 0
]

{ #category : 'running' }
LPMachine >> stopWith: anObject [
	"Stop the machine and hand anObject to whoever waits for it. Does not return."

	outcome := anObject.
	self stopProcesses.
	self class running remove: self ifAbsent: [  ].
	done signal.
	Processor activeProcess terminate
]

{ #category : 'user code' }
LPMachine >> errorIn: aTask is: anError [
	"An error nothing handled in the task's process, still on top of what failed. In user
	code it is the program's own and no reason to stop the kernel: the object that runs the
	code takes it back to where it happened (failedInUserCode:) and does not return here.
	An error in the kernel's code stops the machine."

	| program |
	program := aTask takeUserCode.
	program ifNil: [ ^ self failedWith: anError inTask: aTask handle ].
	^ program failedInUserCode: anError
]

{ #category : 'running' }
LPMachine >> failedWith: anError inTask: aHandle [
	"Stop the machine and leave this process suspended where the error happened."

	failure := LPMachineError new
		           cause: anError;
		           task: aHandle.
	self stopProcesses.
	self class running remove: self ifAbsent: [  ].
	done signal.
	Processor activeProcess suspend
]

{ #category : 'accessing' }
LPMachine >> taskPriority [

	^ taskPriority
]

{ #category : 'accessing' }
LPMachine >> taskPriority: anInteger [
	"The priority all tasks run at. Nothing else in the image should use it."

	taskPriority := anInteger
]

{ #category : 'accessing' }
LPMachine >> timerInterrupt [
	"The interrupt number of the timer."

	^ 0
]

{ #category : 'tasks' }
LPMachine >> unwindTaskAndDo: aBlock [
	"Drop every C call the running task has made, down to the bottom of its process, and
	run aBlock there instead, with the C stack at the task's top again. For entering a
	new program in a task (exec). aBlock must not return."

	^ LPTaskUnwind new
		  block: aBlock;
		  signal
]

{ #category : 'user code' }
LPMachine >> userCode: anObject [
	"The current task runs user code from now on, in anObject, or the kernel's code when
	anObject is nil. While it runs user code, an interrupt is brought to it by sending
	anObject interruptedInUserCode on top of what it is doing; during that send the task
	counts as running the kernel's code. The send comes from here when something is
	already pending. A method of anObject that waits says userCode: nil before it does."

	| task |
	task := current.
	task userCode: anObject.
	anObject ifNil: [ ^ self ].
	[ pending ~~ 0 and: [ interruptFlag ~~ 0 and: [ task userCode notNil ] ] ] whileTrue: [
		task userCode: nil.
		anObject interruptedInUserCode.
		task userCode: anObject ]
]

{ #category : 'running' }
LPMachine >> wait [
	"Wait until the machine has stopped. Answer what it halted with, or nil when the entry
	function returned; signal an LPMachineError when a task stopped with an error."

	done wait.
	done signal.
	failure ifNotNil: [ ^ failure signal ].
	^ outcome
]
