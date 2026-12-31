Extension { #name : 'LPKernelMachine' }

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_enter_user: aHandle _: aStackPointer [
	"void pharo_host_enter_user(long handle, unsigned long sp)

	Drop what the task was running and call the program's _start in its place. _start does
	not return; when it does, the kernel ends the process (pharo_user_returned)."

	| thread |
	thread := self loader
		          threadOf: aHandle
		          kernel: self
		          memory: memory
		          stackPointer: aStackPointer.
	^ self unwindTaskAndDo: [
		  thread start.
		  self fn_pharo_user_returned ]
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_load: anAddress _: aSize _: anInfoAddress [
	"long pharo_host_exec_load(const void *file, unsigned long size, struct pharo_exec *info)

	Answer a handle for the program in the file and fill in what memory its variables
	need (two 32-bit words: size, alignment), or ENOEXEC."

	| handle room |
	handle := self loader load: (memory copyFrom: anAddress + 1 to: anAddress + aSize).
	handle ifNil: [ ^ 16r100000000 - 8 ].
	room := self loader roomOf: handle.
	memory uint32AtOffset: anInfoAddress put: room first.
	memory uint32AtOffset: anInfoAddress + 4 put: room second.
	^ handle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_place: aHandle _: anAddress [
	"int pharo_host_exec_place(long handle, unsigned long data)"

	self loader place: aHandle at: anAddress in: memory.
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_probe: anAddress _: aLength [
	"int pharo_host_exec_probe(const void *head, unsigned int len)"

	^ (self loader canLoad: (memory copyFrom: anAddress + 1 to: anAddress + (aLength min: 4)))
		  ifTrue: [ 1 ]
		  ifFalse: [ 0 ]
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_task_clone: aFunctionNumber _: anArgument _: aStackTop [
	"unsigned long pharo_host_task_clone(long (*entry)(void *), void *arg, unsigned long stack_top)

	Called by the kernel inside a system call of a user program (clone, for vfork). The new
	task gets a copy of the program's calls, taken now, while they all wait for this system
	call. When the task first runs it calls the kernel's entry function, and then the copy
	goes on with what that answered as the result of its system call. The copy runs in the
	same instance of the program: the same memory and the same stack pointer."

	| task calls |
	calls := self userCallsOfRunningProgram.
	task := self newTask.
	task stackTop: aStackTop.
	self startTask: task doing: [
		| result |
		result := self perform: (functionTable at: aFunctionNumber) with: anArgument.
		self continue: calls with: result.
		self fn_pharo_user_returned ].
	^ task handle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> continue: aContext with: aValue [
	"Go on in aContext, the top of a copied chain of a program's calls that waits for the
	result of its system call, with aValue as that result. When the chain's last context
	returns, it returns to my sender in my place: I do not return myself."

	| bottom |
	bottom := aContext.
	[ bottom sender isNil ] whileFalse: [ bottom := bottom sender ].
	bottom privSender: thisContext sender.
	thisContext privSender: aContext.
	^ aValue
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> userCallsOfRunningProgram [
	"A copy of the calls the running task's program is in: from the method that passed the
	system call on to me, which is its top, down to the one that called _start. Every
	context in between belongs to the program or to a signal handler that runs on top of
	it. The copy's last context has no sender."

	| context program top |
	context := thisContext.
	[ context receiver isKindOf: LPUserProgram ] whileFalse: [ context := context sender ].
	top := context.
	program := context receiver.
	^ top copyTo: (program callsBelow: top) last sender
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> loader [
	"What turns executable files into classes of user programs."

	^ loader ifNil: [ loader := LPProgramLoader new ]
]
