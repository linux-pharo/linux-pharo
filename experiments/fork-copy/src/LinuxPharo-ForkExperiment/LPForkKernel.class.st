"
I am LPFakeKernel with more than one process, to try fork on a machine without an MMU before the real kernel has it (decision 0018, option 3: copy at fork, exchange at the switch). I do in Smalltalk what the kernel and the image would do between them.

System calls besides my superclass's: clone (220) without CLONE_VM is fork and with it vfork, wait4 (260), sched_yield (124), getpid (172). Tasks run one at a time, each in a Pharo process of its own, and hand over at those calls and when one ends.

fork:

- The chain of contexts is copied from the program's system call method down to its start method, and the program's instance with it (LPChainCopier). The child's process continues the copy with 0 as the result of the system call.
- Parent and child claim the same ranges of memory: the program's variables and what it mapped, and its stack. The contents are copied once, to a save area. Whoever is not in place has its contents in a save area, and placing a task exchanges the ranges with its save area (place:). When the task in place has ended, the next one is copied in and nothing is exchanged. A claim with one task left is dropped.
- childFirst: the child runs at once and the copy made at fork is the parent's save area. Otherwise the parent goes on and the copy is the child's.

vfork: the chain is copied, the instance and the memory are shared, and the parent waits until the child ends. An execve is not imitated: a child that would call it calls exit here, which drops its claim in the same way.

A memory of its own (ownMemory: true) is another way to give the child its memory, tried beside the first: every process has a ByteArray to itself, with its variables and its stack at the same addresses as in every other process. A fork copies the parent's whole memory into a new ByteArray for the child's instance. Nothing is exchanged: a switch makes the memory I read and write for system calls the one of the task that runs (place:), which is one assignment. Memory that a process maps is added at the end of its ByteArray, above the stack, so a process's memory is as large as what it uses and no larger. I stand for the kernel here too: the kernel proper would keep a memory of its own and reach a process's only through the calls for user memory, which uaccess.st times.

What I count is in the accessing protocol; times are in microseconds.
"
Class {
	#name : 'LPForkKernel',
	#superclass : 'LPFakeKernel',
	#instVars : [
		'tasks',
		'current',
		'done',
		'ended',
		'inPlace',
		'scratch',
		'copierMode',
		'childFirst',
		'exchanging',
		'stackSize',
		'chainRepeats',
		'forks',
		'switches',
		'copies',
		'copiedBytes',
		'exchanges',
		'exchangedBytes',
		'memoryMicroseconds',
		'chainContexts',
		'chainMethods',
		'chainFirstMicroseconds',
		'chainLeastMicroseconds',
		'lastPid',
		'ownMemory',
		'dataStart',
		'dataBase',
		'reuse',
		'spare'
	],
	#category : 'LinuxPharo-ForkExperiment',
	#package : 'LinuxPharo-ForkExperiment'
}

{ #category : 'accessing' }
LPForkKernel >> chainContexts [
	"The number of contexts in the chain the last fork copied."

	^ chainContexts
]

{ #category : 'accessing' }
LPForkKernel >> chainFirstMicroseconds [
	"The time of the copy the last fork used. It is the first look at the chain, so it
	includes making context objects for frames that had none."

	^ chainFirstMicroseconds
]

{ #category : 'accessing' }
LPForkKernel >> chainLeastMicroseconds [
	"The least time of the copies the last fork made again and threw away (chainRepeats:)."

	^ chainLeastMicroseconds
]

{ #category : 'accessing' }
LPForkKernel >> chainMethods [
	"The methods and blocks that had a context in the chain the last fork copied."

	^ chainMethods
]

{ #category : 'accessing' }
LPForkKernel >> chainRepeats: anInteger [

	chainRepeats := anInteger
]

{ #category : 'accessing' }
LPForkKernel >> childFirst: aBoolean [

	childFirst := aBoolean
]

{ #category : 'memory' }
LPForkKernel >> claimSize [
	"The bytes a fork would copy now."

	ownMemory ifTrue: [ ^ memory size ].
	^ self sizeOf: self currentRanges
]

{ #category : 'system calls' }
LPForkKernel >> cloneWithFlags: flags [
	"clone(flags, ...): with CLONE_VM it is taken for vfork."

	^ self fork: (flags bitAnd: 16r100) ~= 0
]

{ #category : 'accessing' }
LPForkKernel >> copiedBytes [

	^ copiedBytes
]

{ #category : 'accessing' }
LPForkKernel >> copierMode: aSymbol [
	"#full or #chain, see LPChainCopier."

	copierMode := aSymbol
]

{ #category : 'accessing' }
LPForkKernel >> copies [
	"How often the claimed ranges were copied one way: at fork, and to put the last
	claimant back."

	^ copies
]

{ #category : 'memory' }
LPForkKernel >> copyIn: aByteArray ranges: ranges [

	| offset |
	offset := 0.
	ranges do: [ :each |
		memory replaceFrom: each first + 1 to: each last with: aByteArray startingAt: offset + 1.
		offset := offset + each last - each first ].
	copies := copies + 1.
	copiedBytes := copiedBytes + offset
]

{ #category : 'memory' }
LPForkKernel >> copyOfMemory [
	"A new ByteArray with the contents of the running task's memory: all a fork copies
	where every process has a memory of its own. Not memory copy: when the VM has no free
	chunk of that size, its primitive fails instead of asking for more memory, and the
	method then copies one byte at a time in Smalltalk (5 ms for 1 MiB, measured)."

	| started copy |
	started := Time microsecondClockValue.
	copy := (spare notNil and: [ spare size = memory size ])
		        ifTrue: [ spare ]
		        ifFalse: [ ByteArray new: memory size ].
	spare := nil.
	copy replaceFrom: 1 to: memory size with: memory startingAt: 1.
	memoryMicroseconds := memoryMicroseconds + (Time microsecondClockValue - started).
	copies := copies + 1.
	copiedBytes := copiedBytes + copy size.
	^ copy
]

{ #category : 'memory' }
LPForkKernel >> copyOut: ranges [

	| buffer offset |
	buffer := ByteArray new: (self sizeOf: ranges).
	offset := 0.
	ranges do: [ :each |
		buffer replaceFrom: offset + 1 to: offset + each last - each first with: memory startingAt: each first + 1.
		offset := offset + each last - each first ].
	copies := copies + 1.
	copiedBytes := copiedBytes + offset.
	^ buffer
]

{ #category : 'memory' }
LPForkKernel >> currentRanges [
	"What a process owns here: from its variables to the end of what it mapped, and its
	stack. Each range is first address and the address after the last."

	^ {
		  { dataStart. heapEnd }.
		  { stackLimit. memory size } }
]

{ #category : 'accessing' }
LPForkKernel >> dataBase [
	"What an instance of the program needs to find its variables in my memory."

	^ dataBase
]

{ #category : 'tasks' }
LPForkKernel >> ended [
	"The tasks in the order they ended."

	^ ended
]

{ #category : 'tasks' }
LPForkKernel >> enter: top bottom: bottom [
	"Run a copied chain in the active process. Its top context gets 0 as the result of the
	send it was waiting for, the system call. What its bottom context returns comes back
	here as the result of the send below."

	^ self jumpTo: top bottom: bottom
]

{ #category : 'memory' }
LPForkKernel >> exchange: aByteArray ranges: ranges [
	"Three copies through a buffer that is kept."

	| size offset |
	size := aByteArray size.
	(scratch isNil or: [ scratch size < size ]) ifTrue: [ scratch := ByteArray new: size ].
	offset := 0.
	ranges do: [ :each |
		| length |
		length := each last - each first.
		scratch replaceFrom: 1 to: length with: memory startingAt: each first + 1.
		memory replaceFrom: each first + 1 to: each last with: aByteArray startingAt: offset + 1.
		aByteArray replaceFrom: offset + 1 to: offset + length with: scratch startingAt: 1.
		offset := offset + length ].
	exchanges := exchanges + 1.
	exchangedBytes := exchangedBytes + offset
]

{ #category : 'accessing' }
LPForkKernel >> exchangedBytes [

	^ exchangedBytes
]

{ #category : 'accessing' }
LPForkKernel >> exchanges [

	^ exchanges
]

{ #category : 'accessing' }
LPForkKernel >> exchanging: aBoolean [
	"false: a forked child gets its own chain and instance and shares the memory, so that
	the time of a switch without an exchange can be read. Its results are wrong."

	exchanging := aBoolean
]

{ #category : 'tasks' }
LPForkKernel >> finish: aTask status: anInteger [
	"aTask's program has ended and this is the end of its process: wake who waits for it and
	hand over."

	| next |
	aTask
		status: anInteger;
		state: #zombie.
	ended add: aTask.
	self release: aTask.
	aTask parent ifNotNil: [ :parent |
		(#( #waiting #vfork ) includes: parent state) ifTrue: [ parent state: #ready ] ].
	next := self nextReadyAfter: aTask.
	next ifNil: [ ^ done signal ].
	current := next.
	self place: next.
	next state: #running.
	next semaphore signal
]

{ #category : 'system calls' }
LPForkKernel >> fork: shared [
	"clone. Answer the child's number to the parent; the child gets 0 from enter:bottom:."

	| parent top bottom copier program child started |
	parent := current.
	top := self systemCallContextOf: parent program.
	bottom := self startContextOf: parent program below: top.
	program := shared
		           ifTrue: [ parent program ]
		           ifFalse: [ parent program copy ].
	started := Time microsecondClockValue.
	copier := self newCopierFrom: parent program to: program.
	copier copyFrom: top through: bottom.
	chainFirstMicroseconds := Time microsecondClockValue - started.
	shared ifFalse: [ program mapContextsWith: copier ].
	(ownMemory and: [ shared not ]) ifTrue: [ program memory: self copyOfMemory ].
	chainContexts := copier copiedContexts.
	chainMethods := copier copiedMethods.
	chainLeastMicroseconds := nil.
	chainRepeats timesRepeat: [
		| again |
		started := Time microsecondClockValue.
		again := self newCopierFrom: parent program to: program.
		again copyFrom: top through: bottom.
		chainLeastMicroseconds := Time microsecondClockValue - started min: (chainLeastMicroseconds ifNil: [ SmallInteger maxVal ]) ].
	forks := forks + 1.
	lastPid := lastPid + 1.
	child := LPForkTask new
		         pid: lastPid;
		         parent: parent;
		         program: program;
		         yourself.
	tasks add: child.
	self start: child entering: [ self enter: (copier mapped: top) bottom: (copier mapped: bottom) ].
	(shared or: [ exchanging not or: [ ownMemory ] ]) ifFalse: [ self share: parent with: child ].
	(shared or: [ childFirst ]) ifTrue: [
		parent state: (shared
				 ifTrue: [ #vfork ]
				 ifFalse: [ #ready ]).
		self switchTo: child ].
	^ child pid
]

{ #category : 'accessing' }
LPForkKernel >> forks [

	^ forks
]

{ #category : 'tasks' }
LPForkKernel >> jumpTo: top bottom: bottom [
	"The bottom of the chain returns to my sender, as I would have. I return into the top
	of the chain."

	bottom privSender: thisContext sender.
	thisContext privSender: top.
	^ 0
]

{ #category : 'loading' }
LPForkKernel >> load: aModule [
	"Translate the program and write its variables into my memory. The class is a subclass
	of LPForkProgram and can be placed in any memory (useProgramOf:)."

	programClass := LPForkProgram translate: aModule.
	self placeProgram.
	^ programClass
]

{ #category : 'system calls' }
LPForkKernel >> mapAnonymous: aSize [
	"With a memory of its own, a process gets what it maps at the end of its ByteArray,
	which grows by that much: a new ByteArray with the old contents, handed to the
	instance. Otherwise as in my superclass."

	| address grown |
	ownMemory ifFalse: [ ^ super mapAnonymous: aSize ].
	address := memory size.
	grown := ByteArray new: address + (aSize + 4095 // 4096 * 4096).
	grown replaceFrom: 1 to: address with: memory startingAt: 1.
	memory := grown.
	current program memory: grown.
	^ address
]

{ #category : 'accessing' }
LPForkKernel >> memoryMicroseconds [
	"The time spent copying and exchanging claimed ranges."

	^ memoryMicroseconds
]

{ #category : 'tasks' }
LPForkKernel >> newCopierFrom: aProgram to: another [

	^ LPChainCopier new
		  mode: copierMode;
		  replace: aProgram with: another;
		  yourself
]

{ #category : 'accessing' }
LPForkKernel >> ownMemory: aBoolean [
	"Whether every process has a ByteArray to itself. Set before the program is loaded or
	taken over, because the memory then starts as small as the program: one unused page,
	the variables, the stack."

	ownMemory := aBoolean
]

{ #category : 'accessing' }
LPForkKernel >> reuse: aBoolean [
	"With a memory of its own: whether the memory of a process that ended is kept for the
	next fork, when it has the size that fork needs. A fork then allocates nothing."

	reuse := aBoolean
]

{ #category : 'loading' }
LPForkKernel >> placeProgram [
	"Write the variables of the program into my memory. Where every process has its own
	memory, that memory is made here: one page that stays unused, the variables, and the
	stack above them, with nothing above the stack."

	| room |
	room := programClass dataSize + 4095 // 4096 * 4096.
	dataStart := ownMemory
		             ifTrue: [ 4096 ]
		             ifFalse: [ 16r10000 ].
	ownMemory ifTrue: [ memory := ByteArray new: dataStart + room + stackSize + 4096 ].
	dataBase := programClass placeDataIn: memory at: dataStart.
	heapEnd := dataStart + room
]

{ #category : 'tasks' }
LPForkKernel >> nextReadyAfter: aTask [
	"Round robin in the order the tasks were made. nil when no other task can run."

	| index |
	index := tasks indexOf: aTask.
	1 to: tasks size - 1 do: [ :step |
		| candidate |
		candidate := tasks at: index + step - 1 \\ tasks size + 1.
		candidate state == #ready ifTrue: [ ^ candidate ] ].
	^ nil
]

{ #category : 'memory' }
LPForkKernel >> place: aTask [
	"Make the claimed ranges hold aTask's contents."

	| claim holder started |
	ownMemory ifTrue: [
		memory := aTask program memory.
		^ self ].
	claim := aTask claim ifNil: [ ^ self ].
	holder := inPlace at: claim ifAbsent: [ nil ].
	holder == aTask ifFalse: [
		started := Time microsecondClockValue.
		holder
			ifNil: [ self copyIn: aTask saved ranges: claim ]
			ifNotNil: [
				self exchange: aTask saved ranges: claim.
				holder saved: aTask saved ].
		aTask saved: nil.
		inPlace at: claim put: aTask.
		memoryMicroseconds := memoryMicroseconds + (Time microsecondClockValue - started) ].
	(tasks count: [ :each | each claim == claim ]) = 1 ifTrue: [
		aTask claim: nil.
		inPlace removeKey: claim ]
]

{ #category : 'accessing' }
LPForkKernel >> programClass [

	^ programClass
]

{ #category : 'memory' }
LPForkKernel >> release: aTask [
	"aTask ended: it claims nothing any more. Nothing is copied here; the next task to run
	is put in place when it runs."

	| claim |
	(ownMemory and: [ tasks noneSatisfy: [ :each | each ~~ aTask and: [ each program == aTask program ] ] ]) ifTrue: [
		"Its memory goes with it: the task stays in ended, and would keep it. With
		reuse: the memory waits for the next fork, which needs no new one then."
		reuse ifTrue: [ spare := aTask program memory ].
		aTask program memory: #[  ] ].
	claim := aTask claim ifNil: [ ^ self ].
	aTask
		claim: nil;
		saved: nil.
	(inPlace at: claim ifAbsent: [ nil ]) == aTask ifTrue: [ inPlace removeKey: claim ].
	tasks
		detect: [ :each | each claim == claim ]
		ifFound: [ :other |
			((tasks count: [ :each | each claim == claim ]) = 1 and: [ (inPlace at: claim ifAbsent: [ nil ]) == other ])
				ifTrue: [
					other claim: nil.
					inPlace removeKey: claim ] ]
]

{ #category : 'running' }
LPForkKernel >> run: arguments environment: environment [
	"Start the loaded program as task 1 and wait until no task can run. Answer whether that
	happened within 30 seconds; how the tasks ended is in ended."

	| stack first timedOut |
	stack := self pushArguments: arguments environment: environment.
	stackLimit := stack - stackSize // 4096 * 4096.
	first := LPForkTask new
		         pid: 1;
		         program: (programClass on: self memory: memory stackPointer: stack dataBase: dataBase);
		         yourself.
	tasks add: first.
	lastPid := 1.
	current := first.
	self start: first entering: [ first program start ].
	first state: #running.
	first semaphore signal.
	timedOut := done waitTimeoutSeconds: 30.
	timedOut ifTrue: [ tasks do: [ :each | each process terminate ] ].
	^ timedOut not
]

{ #category : 'initialization' }
LPForkKernel >> setMemory: aByteArray [

	super setMemory: aByteArray.
	tasks := OrderedCollection new.
	ended := OrderedCollection new.
	done := Semaphore new.
	inPlace := IdentityDictionary new.
	copierMode := #full.
	childFirst := true.
	exchanging := true.
	ownMemory := false.
	reuse := false.
	stackSize := 32 * 1024.
	chainRepeats := 0.
	forks := switches := copies := copiedBytes := exchanges := exchangedBytes := memoryMicroseconds := 0
]

{ #category : 'memory' }
LPForkKernel >> share: parent with: child [
	"One copy. Whoever goes on running stays in place, and the copy is the other's."

	| claim buffer started |
	claim := parent claim.
	claim
		ifNil: [
			claim := self currentRanges.
			parent claim: claim.
			inPlace at: claim put: parent ]
		ifNotNil: [
			(self sizeOf: claim) = self claimSize ifFalse: [
				^ Error signal: 'not imitated: fork after memory was mapped while a relative by fork is alive' ] ].
	child claim: claim.
	started := Time microsecondClockValue.
	buffer := self copyOut: claim.
	memoryMicroseconds := memoryMicroseconds + (Time microsecondClockValue - started).
	childFirst
		ifTrue: [
			parent saved: buffer.
			inPlace at: claim put: child ]
		ifFalse: [ child saved: buffer ]
]

{ #category : 'memory' }
LPForkKernel >> sizeOf: ranges [

	^ ranges inject: 0 into: [ :sum :each | sum + each last - each first ]
]

{ #category : 'accessing' }
LPForkKernel >> stackSize: anInteger [

	stackSize := anInteger
]

{ #category : 'tasks' }
LPForkKernel >> start: aTask entering: aBlock [
	"Make aTask's process. It runs aBlock when the task is first switched to, and the task
	ends when the program exits, fails or returns."

	| process |
	process := [
	           | status |
	           aTask semaphore wait.
	           status := [
	                     [
	                     aBlock value.
	                     nil ]
		                     on: LPProgramExited
		                     do: [ :exited | exited return: exited code ] ]
		                     on: Error
		                     do: [ :error |
			                     aTask failure: error description.
			                     error return: 125 ].
	           status ifNil: [
		           aTask failure: '_start returned'.
		           status := 125 ].
	           self finish: aTask status: status ] newProcess.
	process priority: Processor activePriority.
	aTask process: process.
	process resume
]

{ #category : 'tasks' }
LPForkKernel >> startContextOf: aProgram below: aContext [
	"The bottom of a program's chain: its start method."

	| context |
	context := aContext.
	[ context receiver == aProgram and: [ context selector == #start ] ] whileFalse: [
		context := context sender.
		context ifNil: [ ^ Error signal: 'no start context' ] ].
	^ context
]

{ #category : 'accessing' }
LPForkKernel >> switches [

	^ switches
]

{ #category : 'tasks' }
LPForkKernel >> switchTo: aTask [
	"From the running task to aTask; returns when the running task runs again."

	| me |
	me := current.
	aTask ifNil: [ ^ Error signal: 'no task can run' ].
	switches := switches + 1.
	current := aTask.
	self place: aTask.
	aTask state: #running.
	aTask semaphore signal.
	me semaphore wait
]

{ #category : 'system calls' }
LPForkKernel >> syscall: aNumber with: arguments [

	aNumber = 220 ifTrue: [ ^ self cloneWithFlags: arguments first ].
	aNumber = 260 ifTrue: [ ^ self wait: arguments second ].
	aNumber = 124 ifTrue: [ ^ self yield ].
	aNumber = 172 ifTrue: [ ^ current pid ].
	^ super syscall: aNumber with: arguments
]

{ #category : 'tasks' }
LPForkKernel >> systemCallContextOf: aProgram [
	"The top of what fork copies of a program's chain: the method that sent the system
	call to me. Above it are my own contexts, which the child does not get."

	| context |
	context := thisContext.
	[ context receiver == aProgram and: [ context selector == #fn___pharo_syscall:_:_:_:_:_:_: ] ] whileFalse: [
		context := context sender.
		context ifNil: [ ^ Error signal: 'no system call context' ] ].
	^ context
]

{ #category : 'loading' }
LPForkKernel >> useProgramOf: aKernel [
	"Run the program aKernel loaded, without translating it again: the same class, its
	variables written into my memory."

	programClass := aKernel programClass.
	self placeProgram
]

{ #category : 'system calls' }
LPForkKernel >> wait: aStatusAddress [
	"wait4 for any child. The status is written when the caller runs again, that is, when
	its memory is in place."

	| me child |
	me := current.
	[
	child := tasks
		         detect: [ :each | each parent == me and: [ each state == #zombie ] ]
		         ifNone: [ nil ].
	child isNil ] whileTrue: [
		(tasks anySatisfy: [ :each | each parent == me ]) ifFalse: [ "ECHILD" ^ self error: 10 ].
		me state: #waiting.
		self switchTo: (self nextReadyAfter: me) ].
	tasks remove: child.
	aStatusAddress = 0 ifFalse: [ memory uint32AtOffset: aStatusAddress put: (child status bitShift: 8) ].
	^ child pid
]

{ #category : 'system calls' }
LPForkKernel >> yield [
	"sched_yield"

	| me next |
	me := current.
	me state: #ready.
	next := self nextReadyAfter: me.
	next
		ifNil: [ me state: #running ]
		ifNotNil: [ self switchTo: next ].
	^ 0
]
