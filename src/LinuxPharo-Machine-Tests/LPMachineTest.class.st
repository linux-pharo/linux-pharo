"
I run the small kernel of checks/small-kernel on an LPMachine and check what a kernel relies on: tasks switch in the order the kernel decides, interrupts wait while they are disabled and none is lost, the machine uses no CPU while it idles, the timer comes on time, and stopping reaches whoever started the machine.

A scenario halts with the number of things that went wrong, so most tests expect 0. What each scenario does is in checks/small-kernel/scenarios.c.

The machine runs outside the test's execution environment: SUnit keeps every process a test forks and terminates it afterwards, which would hide whether the tasks that ended were released.
"
Class {
	#name : 'LPMachineTest',
	#superclass : 'TestCase',
	#instVars : [
		'machine'
	],
	#category : 'LinuxPharo-Machine-Tests',
	#package : 'LinuxPharo-Machine-Tests'
}

{ #category : 'helpers' }
LPMachineTest >> cpuMilliseconds [
	"The CPU time used by the thread that runs the image's processes, which is the one that
	reads this file; nil where /proc does not say. The VM's other thread, its heartbeat, is
	left out: it wakes every 2 ms whatever the machine does, and the kernel of a sandbox
	(gVisor) charged it anything from nothing to a quarter of a core for that."

	| file fields |
	file := '/proc/thread-self/stat' asFileReference.
	file exists ifFalse: [ ^ nil ].
	fields := (file readStreamDo: [ :stream | stream upToEnd ]) substrings.
	"Fields 14 and 15 are user and system time in ticks of 10 ms. The second field is the
	thread's name in parentheses, without spaces for a Pharo VM."
	^ ((fields at: 14) asInteger + (fields at: 15) asInteger) * 10
]

{ #category : 'running' }
LPMachineTest >> defaultTimeLimit [

	^ 2 minutes
]

{ #category : 'helpers' }
LPMachineTest >> median: aCollection [

	^ aCollection asSortedCollection asArray at: aCollection size + 1 // 2
]

{ #category : 'helpers' }
LPMachineTest >> run: aFunctionName with: anArray [

	| result |
	DefaultExecutionEnvironment beActiveDuring: [ result := machine run: aFunctionName withArguments: anArray ].
	^ result
]

{ #category : 'helpers' }
LPMachineTest >> run: aFunctionName with: anArray amongBusyProcessesCounting: counts [
	"Run the machine while three processes that never wait count at the priorities of the
	image's user interface (40), its finalization (50) and its low-level input (60). All of
	it is set up from a process above the tasks: this one could not even start the machine
	once the busy ones run. Answer what the machine halted with."

	| stop finished result |
	stop := false.
	finished := Semaphore new.
	[
	#( 40 50 60 ) withIndexDo: [ :priority :index |
		[ [ stop ] whileFalse: [ counts at: index put: (counts at: index) + 1 ] ] forkAt: priority ].
	DefaultExecutionEnvironment beActiveDuring: [ machine start: aFunctionName withArguments: anArray ].
	result := [ machine wait ] ensure: [
		          stop := true.
		          finished signal ] ] forkAt: 70.
	finished wait.
	^ result
]

{ #category : 'running' }
LPMachineTest >> setUp [

	super setUp.
	machine := LPSmallKernelMachine flagInImage new
]

{ #category : 'running' }
LPMachineTest >> tearDown [

	machine stop.
	super tearDown
]

{ #category : 'tests - stopping' }
LPMachineTest >> testAnErrorInATaskReachesTheStarter [

	| error |
	error := [
	         self run: 'scenario_task_error' with: #(  ).
	         nil ]
		         on: LPMachineError
		         do: [ :caught | caught return: caught ].
	self assert: error notNil.
	self assert: error task equals: 1.
	self assert: error cause class equals: MessageNotUnderstood.
	self assert: error cause message selector equals: #fn_nothing_defines_this.
	self assert: (error messageText includesSubstring: 'fn_nothing_defines_this').
	"The C calls of the task that failed can still be walked."
	self assert: (error signalerContext stack anySatisfy: [ :context | context selector = #fn_broken_task: ]).
	self deny: machine isRunning
]

{ #category : 'tests - interrupts' }
LPMachineTest >> testAnInterruptWakesATaskAndSwitchesToIt [

	self assert: (self run: 'scenario_preempt' with: #( 2000000 5 )) equals: 0.
	self assert: (machine result: 8) > 0
]

{ #category : 'tests - user code' }
LPMachineTest >> testAnInterruptReachesUserCodeAfterAWaitThatDidNotSaySo [
	"The task waits in the image for 30 ms while it claims to run user code. The call is
	not put on top of the wait, which lasts its time, and comes when the loop runs."

	self assert: (self run: 'scenario_user_loop' with: #( 2000000 5 3 )) equals: 0.
	self assert: (machine result: 10) > 0.
	self assert: (machine result: 11) equals: 0
]

{ #category : 'tests - user code' }
LPMachineTest >> testAnInterruptReachesUserCodeAndSwitchesTasks [
	"A loop that never enters the kernel. Each tick has to be brought into it, and the
	sleeping task runs only when the call on top of the loop switches to it."

	self assert: (self run: 'scenario_user_loop' with: #( 2000000 20 0 )) equals: 0.
	self assert: (machine result: 10) >= 20.
	self assert: (machine result: 8) > 0
]

{ #category : 'tests - user code' }
LPMachineTest >> testAnInterruptReachesUserCodeBetweenLongPrimitives [

	self assert: (self run: 'scenario_user_loop' with: #( 2000000 20 1 )) equals: 0.
	self assert: (machine result: 10) >= 20
]

{ #category : 'tests - user code' }
LPMachineTest >> testAnInterruptReachesUserCodeThatWaitsInTheImage [
	"Every round of the loop waits 3 ms in the image and says so. No wait ends early, and
	what became pending during a wait is taken when the task says it runs user code again."

	self assert: (self run: 'scenario_user_loop' with: #( 2000000 20 2 )) equals: 0.
	self assert: (machine result: 10) >= 20.
	self assert: (machine result: 11) equals: 0
]

{ #category : 'tests - interrupts' }
LPMachineTest >> testAPreemptiveInterruptArrivesAtABackwardJump [
	"The loop never passes a point where interrupts are enabled again. A device process
	that calls the handler itself still gets through; the default delivery does not."

	machine preemptive: true.
	self assert: (self run: 'scenario_busy' with: #( 2000000 20 0 )) equals: 0.
	machine := LPSmallKernelMachine flagInImage new.
	self assert: (self run: 'scenario_busy' with: #( 2000000 5 0 )) equals: 1.
	machine := LPSmallKernelMachine flagInImage new.
	self assert: (self run: 'scenario_busy' with: #( 2000000 20 1 )) equals: 0
]

{ #category : 'tests - stopping' }
LPMachineTest >> testAPanicReachesTheStarter [

	| error |
	error := [
	         self run: 'scenario_panic' with: #(  ).
	         nil ]
		         on: LPMachineError
		         do: [ :caught | caught return: caught ].
	self assert: error notNil.
	self assert: error cause class equals: LPKernelPanic.
	self assert: error cause messageText equals: 'small kernel: scenario_panic'.
	self assert: (error signalerContext stack anySatisfy: [ :context | context selector = #fn_scenario_panic ])
]

{ #category : 'tests - stopping' }
LPMachineTest >> testARestartStartsFromTheFirstMemory [

	self assert: (self run: 'scenario_restart' with: #( 2 )) equals: 20.
	self assert: machine restartCount equals: 2
]

{ #category : 'tests - tasks' }
LPMachineTest >> testFiveTasksTakeTurns [

	self assert: (self run: 'scenario_turns' with: #( 5 2000 )) equals: 0.
	self assert: (machine result: 0) equals: 10005
]

{ #category : 'tests - stopping' }
LPMachineTest >> testHaltAnswersItsCode [

	self assert: (self run: 'scenario_halt' with: #( 7 )) equals: 7.
	self deny: machine isRunning
]

{ #category : 'tests - interrupts' }
LPMachineTest >> testInterruptsWaitWhileTheyAreDisabled [

	self assert: (self run: 'scenario_irq_mask' with: #( 1000 )) equals: 0.
	self assert: (machine result: 5) equals: 1003.
	"The timer's handler ran after interrupts were enabled again, not before."
	self assert: (machine result: 4) >= (machine result: 3)
]

{ #category : 'tests - interrupts' }
LPMachineTest >> testInterruptsWaitWhileTheyAreDisabledWithTheFlagInMemory [

	machine := LPSmallKernelMachine flagInMemory new.
	self assert: (self run: 'scenario_irq_mask' with: #( 1000 )) equals: 0.
	self assert: (machine result: 5) equals: 1003
]

{ #category : 'tests - tasks' }
LPMachineTest >> testOtherProcessesOfTheImageDoNotDisturb [
	"Busy processes at the priorities the image itself uses, below the tasks. While the
	kernel computes they get nothing; while it idles they run, and the timer still comes."

	| counts late |
	counts := Array new: 3 withAll: 0.
	self assert: (self run: 'scenario_turns' with: #( 3 2000 ) amongBusyProcessesCounting: counts) equals: 0.
	self assert: (machine result: 0) equals: 6003.
	self assert: counts equals: #( 0 0 0 ).

	machine := LPSmallKernelMachine flagInImage new.
	self assert: (self run: 'scenario_sleepers' with: #( 5000000 100 2 ) amongBusyProcessesCounting: counts) equals: 0.
	late := machine samples.
	self assert: late size >= 100.
	self assert: (self median: late) < 5000000.
	"The highest of the busy processes ran while the kernel idled."
	self assert: (counts at: 3) > 0
]

{ #category : 'tests - stopping' }
LPMachineTest >> testReturningFromTheEntryFunctionStopsTheMachine [

	self assert: (self run: 'scenario_returns' with: #(  )) equals: nil.
	self deny: machine isRunning
]

{ #category : 'tests - idle' }
LPMachineTest >> testSleepingUsesNoCpu [
	"Two seconds in which three tasks wake every 100 ms and nothing else happens."

	| cpu wall |
	cpu := self cpuMilliseconds.
	cpu ifNil: [ ^ self skip: 'No /proc/thread-self/stat to read the CPU time from' ].
	wall := Time millisecondClockValue.
	self assert: (self run: 'scenario_sleepers' with: #( 100000000 20 3 )) equals: 0.
	wall := Time millisecondClockValue - wall.
	cpu := self cpuMilliseconds - cpu.
	self assert: wall >= 1990 description: 'Twenty ticks of 100 ms took only ' , wall printString , ' ms'.
	self assert: (machine result: 1) >= 20.
	self assert: (machine result: 6) equals: 3.
	self assert: cpu < (wall // 10) description: 'Used ' , cpu printString , ' ms of CPU in ' , wall printString , ' ms'
]

{ #category : 'tests - tasks' }
LPMachineTest >> testTasksThatEndAreReleased [

	| before after |
	3 timesRepeat: [ Smalltalk garbageCollect ].
	before := Process allInstances size.
	self assert: (self run: 'scenario_exits' with: #( 500 )) equals: 0.
	self assert: (machine result: 9) equals: 500.
	3 timesRepeat: [ Smalltalk garbageCollect ].
	after := Process allInstances size.
	self assert: after - before < 5
]

{ #category : 'tests - time' }
LPMachineTest >> testTheClockNeverGoesBackAndStartsNearZero [

	| first second |
	DefaultExecutionEnvironment beActiveDuring: [ machine start: 'scenario_sleepers' withArguments: #( 10000000 3 1 ) ].
	first := machine fn_pharo_host_clock_ns.
	second := machine fn_pharo_host_clock_ns.
	self assert: machine wait equals: 0.
	self assert: second >= first.
	"Small enough to stay a SmallInteger for decades: nanoseconds since start, not since 1901."
	self assert: first < 60000000000
]

{ #category : 'tests - time' }
LPMachineTest >> testTheTimerIsNeverEarlyAndNoTickIsMissing [

	| late |
	self assert: (self run: 'scenario_sleepers' with: #( 2000000 250 1 )) equals: 0.
	late := machine samples.
	self assert: late size >= 250.
	self assert: (machine result: 2) >= 250.
	"A tick that came before its time would show as a huge unsigned number."
	self assert: late max < 4000000000.
	"All 250 sleeps took at least 250 periods."
	self assert: (machine result: 7) >= 500000.
	self assert: (self median: late) < 20000000
]

{ #category : 'tests - tasks' }
LPMachineTest >> testTwoTasksTakeTurns [
	"10,000 switches between two tasks, each checking that it runs when it should, and one switch in and out."

	self assert: (self run: 'scenario_turns' with: #( 2 5000 )) equals: 0.
	self assert: (machine result: 0) equals: 10002
]

{ #category : 'tests - tasks' }
LPMachineTest >> testUnwindingATaskRunsABlockAtItsBottom [

	self assert: (self run: 'scenario_unwind' with: #(  )) equals: 5
]
