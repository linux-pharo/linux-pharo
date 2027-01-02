"
I am a user program of the Linux that runs in this image. The C functions of one executable are methods of one of my subclasses (the class is the program's text), and an instance is one thread of a process that runs it.

- memory: the memory of my process, a ByteArray that the kernel's memory is no part of (LPUserMemory; in an LPFakeKernel, that stand-in's one memory). My variables and my stack are at addresses the kernel chose when the program was started, the same in every process.
- stackPointer: the top of this thread's own C stack, a range the kernel chose.
- functionTable: the selectors of this program's functions. A function pointer of a user program is a number in this table, not in the kernel's.
- kernel: what answers system calls. The kernel machine, or an LPFakeKernel.
- threadPointer (from L2PMachine): the value the C library keeps per thread, the address of its thread control block. The thread's own variables (_Thread_local) lie right below it.
- jumps: what __pharo_setjmp remembered, by the address of the C library's buffer.

- dataBase (from L2PMachine): how far this process's variables are from where the program was laid out. The methods of a program hold no address of a variable: they add dataBase to the address the variable was laid out at. One class therefore serves every process that runs the program, wherever the kernel put its variables, and what the JIT made of the methods serves them all.

My class side is what a loader needs. translate: makes the class, once for a program. Its dataSize and dataAlignment say what memory the variables take, before anyone has decided where they go; placeDataIn:at: writes their initial contents at the address the kernel chose, adjusts the words in them that hold addresses of variables, and answers the dataBase of the process.

	programClass := LPUserProgram translate: (L2PBitcodeReader readFile: 'init').
	base := programClass placeDataIn: memory at: 16r20000.
	(programClass on: kernel memory: memory stackPointer: sp dataBase: base) start

Another thread of the process is another instance, made by the first (threadIn:stackPointer:). It shares the memory, the variables and the functions, and has a stack, a threadPointer and jumps of its own. Its first message is startThread in place of start.

What a program asks of the machine it declares as C functions without a body:

	long __pharo_syscall(long nr, long a0, long a1, long a2, long a3, long a4, long a5);
	unsigned long __pharo_get_tp(void);
	void __pharo_set_tp(unsigned long tp);
	long __pharo_setjmp(void *env);
	void __pharo_longjmp(void *env, long value);

A system call is therefore a message: the translated call sends fn___pharo_syscall:_:_:_:_:_:_: to me, and I send fn_pharo_syscall:_:_:_:_:_:_:_: to the kernel with my stack pointer in front. In the real kernel that selector is the C function pharo_syscall() of arch/pharo. When the call is back I ask the kernel for signal frames (fn_pharo_signal_frame, the C function pharo_signal_frame()) and run their handlers as ordinary calls on top of what was running.

The kernel machine has to know whether my task runs the program's code or the kernel's, because an interrupt reaches the two differently. I say userCode: self whenever translated code of the program is about to run (before _start, when a system call is back, before a signal handler) and userCode: nil before I call the kernel. While the mark is set and an interrupt is pending, the machine sends me interruptedInUserCode on top of whatever the program is doing, which is how a program that loops without a system call is made to give way, and gets its signals.

An error in the program's code. A load or store outside of memory, a function pointer that names no function, a division by zero: each is an error in the image that reaches the bottom of the task's process, and the kernel machine sends me failedInUserCode:. Nothing was checked before, so a program pays nothing for it. I drop what the error put on top of the program, tell the kernel (fn_pharo_user_fault, the C function pharo_user_fault() of arch/pharo), which ends the process with SIGSEGV, SIGFPE or SIGILL or hands me a frame for its handler, and after the handler do again what failed. What I do not see is an address that is wrong and still inside my memory: the null pointer is one, as address 0 is a byte like any other.

setjmp and longjmp. A function's state is a context, not bytes in memory, so the C library's setjmp cannot save it; it calls __pharo_setjmp, and I remember the context that called the library's function: where it stood and what its temporaries and its stack held. __pharo_longjmp puts that back and lets that context go on as if the library's function had returned the value. I find the context by how far it is from the bottom of the program's calls, not by identity, so that a child made by vfork, which runs in a copy of the calls, finds its own.

The program starts in the C function _start(long *sp). Its one argument is the address of argc; argv, envp and the auxiliary vector follow it, as on every Linux.
"
Class {
	#name : 'LPUserProgram',
	#superclass : 'L2PMachine',
	#instVars : [
		'kernel',
		'jumps'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'instance creation' }
LPUserProgram class >> on: aKernel memory: aByteArray stackPointer: anAddress dataBase: aBase [
	"A thread of this program in aByteArray, the kernel's linear memory. The program's
	variables are already there, and aBase is what placing them answered (placeDataIn:at:)."

	^ self basicNew setKernel: aKernel memory: aByteArray stackPointer: anAddress dataBase: aBase
]

{ #category : 'translating' }
LPUserProgram class >> translate: aModule [
	"The class of the program aModule. Its variables are laid out from 0 on and can be
	placed anywhere (L2PMachine class>>placeDataIn:at:)."

	^ self translator compile: aModule
]

{ #category : 'translating' }
LPUserProgram class >> translator [
	"A translator set up for a user program. Function numbers start at 2: a program hands
	function pointers to the kernel as signal handlers, where 0 and 1 mean `default` and
	`ignore` (SIG_DFL, SIG_IGN). A function that cannot be translated ends the process
	when it is called, not the loading of the program. The methods take the addresses of
	the program's variables from the process (relativeData:).

	Not called compiler: that is what the system asks a class for to compile its methods.
	The translator is looked up by name: an image that only runs programs does not hold it,
	and gets its programs as method files (LPProgramLoader)."

	^ (Smalltalk globals at: #L2PModuleCompiler) new
		  machineSuperclass: self;
		  firstFunctionNumber: 2;
		  firstDataAddress: 0;
		  relativeData: true;
		  stubUnsupported: true;
		  yourself
]

{ #category : 'jumps' }
LPUserProgram >> callsBelow: aContext [
	"The contexts of my program's calls from aContext down to the one that called _start, or
	the first function of a thread, which is last."

	| contexts context program thread |
	program := LPUserProgram >> #start.
	thread := LPUserProgram >> #startThread.
	contexts := OrderedCollection new.
	context := aContext.
	[
	contexts add: context.
	context method == program or: [ context method == thread ] ] whileFalse: [ context := context sender ].
	^ contexts
]

{ #category : 'errors' }
LPUserProgram >> addressOf: aSelector with: anArray [
	"The address that the program used in a send that failed, for the signal's siginfo. Of a
	range, the first address of it that is outside of my memory."

	| outside |
	outside := [ :start :length |
	           start + length <= memory size
		           ifTrue: [ nil ]
		           ifFalse: [ start max: memory size ] ].
	"A system call fails in the program when its stack, or the word of a cancellation point,
	is outside."
	((aSelector beginsWith: #fn___pharo_syscall) and: [ stackPointer < 0 ]) ifTrue: [ ^ stackPointer ].
	^ (aSelector caseOf: {
			   ([ #fn_memcpy:_:_: ] -> [
				(outside value: anArray first value: anArray third) ifNil: [ outside value: anArray second value: anArray third ] ]).
			   ([ #fn_memmove:_:_: ] -> [
				(outside value: anArray first value: anArray third) ifNil: [ outside value: anArray second value: anArray third ] ]).
			   ([ #fn_memset:_:_: ] -> [ outside value: anArray first value: anArray third ]).
			   ([ #clearMemoryAt:size: ] -> [ outside value: anArray first value: anArray second ]).
			   ([ #replaceFrom:to:with:startingAt: ] -> [
				| length |
				length := anArray second - anArray first + 1.
				(outside value: anArray first - 1 value: length) ifNil: [ outside value: anArray fourth - 1 value: length ] ]).
			   ([ #from:to:put: ] -> [ outside value: anArray first - 1 value: anArray second - anArray first + 1 ]) }
		   otherwise: [ anArray first ]) ifNil: [ 0 ]
]

{ #category : 'errors' }
LPUserProgram >> failedInUserCode: anError [
	"Sent by the kernel machine on top of an error in my program's code, which has reached
	the bottom of the task's process. The machine has cleared the mark of user code.

	The send that failed waits below for its value. Everything above the program's function
	is dropped, this call is put there in its place, and the kernel is told. It does not
	return when the signal ends the process. When a handler has run and returned, what
	failed is done again, and its value is what the program's function goes on with: a
	handler can have made it possible, by mapping memory for instance, which may have put
	another ByteArray in the place of my memory. What is done again is kept without a
	context and without the memory, for which I stand among the arguments: a fork in the
	handler copies this call, and the child's has to be done in the child's memory."

	| failed receiver selector arguments function saved fault |
	failed := self failedSendBelow: anError signalContext.
	receiver := failed receiver.
	selector := failed selector.
	arguments := failed arguments.
	fault := self faultOf: anError from: receiver selector: selector arguments: arguments.
	receiver == memory ifTrue: [ receiver := nil ].
	arguments := arguments collect: [ :each |
		             each == memory
			             ifTrue: [ self ]
			             ifFalse: [ each ] ].
	function := failed.
	[ self isMyFunction: function ] whileFalse: [ function := function sender ].
	failed := nil.
	thisContext terminateTo: function.
	function := nil.
	saved := stackPointer.
	self tellKernel: fault.
	stackPointer := saved.
	kernel userCode: self.
	^ (receiver ifNil: [ memory ]) perform: selector withArguments: (arguments collect: [ :each |
			   each == self
				   ifTrue: [ memory ]
				   ifFalse: [ each ] ])
]

{ #category : 'errors' }
LPUserProgram >> failedSendBelow: aContext [
	"The context of what a function of my program sent and what led to an error in
	aContext: the one right on top of the function's, or on top of failedInUserCode: when
	what failed was being done again."

	| context |
	context := aContext.
	[ (self isMyFunction: context sender) or: [ context sender method == (LPUserProgram >> #failedInUserCode:) ] ] whileFalse: [
		context := context sender ].
	^ context
]

{ #category : 'errors' }
LPUserProgram >> faultOf: anError from: anObject selector: aSelector arguments: anArray [
	"What the program did, for the kernel: one of the numbers PHARO_FAULT_ of
	arch/pharo/include/asm/host.h, and an address.

	0: an address outside of its memory, or a function pointer that names no function.
	The number of a function is its address; where the table of functions holds nothing,
	the send of nil fails.
	1: a division by zero.
	2: everything else, as it is code that is none: a place declared unreachable, a
	function that is not defined or takes other arguments, an instruction that was not
	translated."

	| code nowhere |
	code := { 2. 0 }.
	nowhere := { 0. 0 }.
	(anError isKindOf: ZeroDivide) ifTrue: [ ^ { 1. 0 } ].
	anObject == functionTable ifTrue: [ ^ { 0. (anArray first bitAnd: 16rFFFFFFFF) } ].
	(anObject == memory or: [ #( #fn_memcpy:_:_: #fn_memmove:_:_: #fn_memset:_:_: #clearMemoryAt:size: #fn___pharo_longjmp:_:
		#fn___pharo_syscall:_:_:_:_:_:_: #fn___pharo_syscall_cp:_:_:_:_:_:_:_: ) includes: aSelector ])
		ifTrue: [ ^ { 0. ((self addressOf: aSelector with: anArray) bitAnd: 16rFFFFFFFF) } ].
	anObject == self ifFalse: [ ^ code ].
	(aSelector == #doesNotUnderstand: and: [ anArray first selector isNil ]) ifTrue: [ ^ nowhere ].
	^ ((aSelector beginsWith: 'perform:') and: [ anArray first isNil ])
		  ifTrue: [ nowhere ]
		  ifFalse: [ code ]
]

{ #category : 'system calls' }
LPUserProgram >> fn___pharo_get_tp [
	"unsigned long __pharo_get_tp(void)"

	^ threadPointer
]

{ #category : 'jumps' }
LPUserProgram >> fn___pharo_longjmp: anAddress _: aValue [
	"void __pharo_longjmp(void *env, long value)

	The function that called the C library's setjmp with this buffer goes on as if that
	call had returned aValue: its context gets back the place, the temporaries and the
	stack it had then, the calls made since are dropped, and aValue is returned to it.
	A function with many values keeps some in Arrays held by temporaries, which get the
	contents they had then too. Variables the program keeps in memory are as they are now, as on every machine."

	| record contexts target |
	record := jumps at: anAddress ifAbsent: [ ^ self error: 'longjmp with a buffer that setjmp has not filled' ].
	contexts := self callsBelow: thisContext.
	target := contexts at: contexts size - (record at: 1) ifAbsent: [ nil ].
	(target notNil and: [ target method == (record at: 2) ]) ifFalse: [
		^ self error: 'longjmp to a function that has returned' ].
	target pc: (record at: 3).
	target stackp: (record at: 4) size.
	(record at: 4) doWithIndex: [ :each :index | target at: index put: each ].
	(record at: 6) keysAndValuesDo: [ :index :contents |
		(target at: index) replaceFrom: 1 to: contents size with: contents startingAt: 1 ].
	stackPointer := record at: 5.
	thisContext terminateTo: target.
	^ aValue
]

{ #category : 'jumps' }
LPUserProgram >> fn___pharo_setjmp: anAddress [
	"long __pharo_setjmp(void *env)

	Called by the C library's setjmp and sigsetjmp, which return what this answers. What is
	remembered is their caller, two contexts up: it waits for the value of the call it made,
	with the arguments already taken from its stack. Those functions must take nothing from
	the C stack, since the stack pointer remembered here is taken to be their caller's."

	| caller values vectors |
	caller := thisContext sender sender.
	values := (1 to: caller stackPtr) collect: [ :index | caller at: index ].
	"The temporaries that hold an Array hold values of the function too."
	vectors := Dictionary new.
	values doWithIndex: [ :each :index | each isArray ifTrue: [ vectors at: index put: each copy ] ].
	jumps at: anAddress put: {
			(self callsBelow: caller) size - 1.
			caller method.
			caller pc.
			values.
			stackPointer.
			vectors }.
	^ 0
]

{ #category : 'system calls' }
LPUserProgram >> fn___pharo_set_tp: anAddress [
	"void __pharo_set_tp(unsigned long tp)"

	threadPointer := anAddress.
	^ 0
]

{ #category : 'system calls' }
LPUserProgram >> fn___pharo_syscall: aNumber _: a0 _: a1 _: a2 _: a3 _: a4 _: a5 [
	"long __pharo_syscall(long nr, long a0, long a1, long a2, long a3, long a4, long a5)

	The stack pointer is put back after the call: a child made by vfork runs on this
	thread's stack and in this object until it starts another program or exits.

	The kernel cannot rewind user code to the call, so a system call that a signal
	interrupted is made again here, once the handlers have run. The kernel answers
	ERESTARTSYS or ERESTARTNOINTR only in that case; user code never sees them.

	A function with a large frame can take the stack below 0 and touch none of it. The
	kernel has no number for that, so it is the program's error here, as a load there is."

	| saved result |
	saved := stackPointer.
	saved < 0 ifTrue: [ memory uint32AtOffset: saved ].
	kernel userCode: nil.
	[
	result := kernel fn_pharo_syscall: saved _: aNumber _: a0 _: a1 _: a2 _: a3 _: a4 _: a5.
	stackPointer := saved.
	self runSignalHandlers.
	stackPointer := saved.
	result = 16rFFFFFE00 or: [ result = 16rFFFFFDFF ] ] whileTrue.
	kernel userCode: self.
	^ result
]

{ #category : 'system calls' }
LPUserProgram >> fn___pharo_syscall_cp: anAddress _: aNumber _: a0 _: a1 _: a2 _: a3 _: a4 _: a5 [
	"long __pharo_syscall_cp(int *state, long nr, long a0, long a1, long a2, long a3, long a4, long a5)

	A system call that is a cancellation point of the C library. The word at anAddress is 1
	while the call may be made, and made again after a signal. A signal handler that cancels
	the thread writes another value, and the call then ends with EINTR. When the kernel has
	given a result that stands, the word becomes 0 before a handler can look at it: what the
	call has done, such as bytes read, must reach the caller. Else as __pharo_syscall.

	The word is read once before the kernel is entered, where a wrong address is an error of
	the program like any other."

	| saved result |
	memory uint32AtOffset: anAddress.
	saved := stackPointer.
	saved < 0 ifTrue: [ memory uint32AtOffset: saved ].
	kernel userCode: nil.
	result := 16rFFFFFE00.
	[
	(memory uint32AtOffset: anAddress) = 1
		ifTrue: [
			result := kernel fn_pharo_syscall: saved _: aNumber _: a0 _: a1 _: a2 _: a3 _: a4 _: a5.
			(result = 16rFFFFFFFC or: [ result = 16rFFFFFE00 or: [ result = 16rFFFFFDFF ] ])
				ifFalse: [ memory uint32AtOffset: anAddress put: 0 ].
			stackPointer := saved.
			self runSignalHandlers.
			stackPointer := saved ]
		ifFalse: [ result := 16rFFFFFFFC ].
	result = 16rFFFFFE00 or: [ result = 16rFFFFFDFF ] ] whileTrue.
	kernel userCode: self.
	^ result
]

{ #category : 'system calls' }
LPUserProgram >> interruptedInUserCode [
	"Sent by the kernel machine on top of whatever my program was doing, when an interrupt
	is pending and the program is not in a system call. The kernel takes the interrupt
	(pharo_user_interrupt() of arch/pharo), may let another task run in between, and may
	have signals for me on the way back. The machine has cleared the mark of user code and
	sets it again when this returns.

	By then my memory may be another ByteArray: another thread, or a handler, has mapped
	memory and the old one was too small; or a handler has forked and this is the child's
	copy. What was interrupted may have the old one on its stack, for a store whose value it
	was computing for instance."

	| saved before |
	saved := stackPointer.
	before := memory.
	kernel fn_pharo_user_interrupt: (saved bitAnd: 16rFFFFFFFF).
	stackPointer := saved.
	self runSignalHandlers.
	stackPointer := saved.
	memory == before ifFalse: [ self replaceMemory: before below: thisContext sender ]
]

{ #category : 'errors' }
LPUserProgram >> isMyFunction: aContext [
	"Whether aContext is a call of a translated function of my program, not of a method that
	the program and the machine give me. A translated method does not know its class, so it
	is looked up."

	^ aContext receiver == self and: [
		  (self class methodDict at: aContext selector ifAbsent: [ nil ]) == aContext method ]
]

{ #category : 'accessing' }
LPUserProgram >> kernel [

	^ kernel
]

{ #category : 'copying' }
LPUserProgram >> mapJumpsWith: aCopier [
	"I am the copy for a child of fork. What setjmp remembered of a context's temporaries
	and stack may be an object that the copy of that context holds its own copy of, such as
	the Array of a function with many values: remember that copy instead."

	jumps := jumps collect: [ :each |
		         | record |
		         record := each copy.
		         record at: 4 put: ((each at: 4) collect: [ :value | aCopier mappedIfCopied: value ]).
		         record ]
]

{ #category : 'accessing' }
LPUserProgram >> memory: aByteArray [
	"Another ByteArray is the memory of my process from now on: a copy for a child of fork,
	or a larger one with the same contents (LPUserMemory)."

	memory := aByteArray
]

{ #category : 'system calls' }
LPUserProgram >> replaceMemory: aByteArray below: aContext [
	"aByteArray was my memory when the code below aContext was interrupted. Put my memory
	of now in its place in every context from there down to my program's function. The
	functions below that one wait for the values of their calls, and a call is never made
	with the memory on the stack (L2PStackPlan)."

	| context |
	context := aContext.
	[ context isNil ] whileFalse: [
		context receiver == aByteArray ifTrue: [ context receiver: memory ].
		1 to: context stackPtr do: [ :index |
			(context at: index) == aByteArray ifTrue: [ context at: index put: memory ] ].
		(self isMyFunction: context) ifTrue: [ ^ self ].
		context := context sender ]
]

{ #category : 'system calls' }
LPUserProgram >> runSignalHandlers [
	"Call the handler of every signal frame the kernel has written to my stack, then tell
	the kernel that the handler is done (rt_sigreturn, number 139, with the stack pointer at
	the frame). A frame starts with four words: the handler, a number in my function table,
	and its three arguments (the signal, siginfo, ucontext). The handler gets as many of
	them as the C function takes, so the C library needs no trampoline.

	Called while the task counts as running the kernel's code, and returns that way: only
	the handler itself is user code."

	| frame selector arguments |
	[ (frame := kernel fn_pharo_signal_frame) = 0 ] whileFalse: [
		[
		stackPointer := frame.
		selector := functionTable at: (memory uint32AtOffset: frame) ifAbsent: [ nil ].
		selector isNil ] whileTrue: [
			"The program named a handler that does not exist: a jump to nowhere."
			self tellKernel: {
					0.
					(memory uint32AtOffset: frame) } ].
		arguments := (1 to: selector numArgs) collect: [ :index |
			             index <= 3
				             ifTrue: [ memory uint32AtOffset: frame + (index * 4) ]
				             ifFalse: [ 0 ] ].
		kernel userCode: self.
		self perform: selector withArguments: arguments.
		kernel userCode: nil.
		stackPointer := frame.
		kernel fn_pharo_syscall: frame _: 139 _: 0 _: 0 _: 0 _: 0 _: 0 _: 0 ]
]

{ #category : 'initialization' }
LPUserProgram >> setKernel: aKernel memory: aByteArray stackPointer: anAddress dataBase: aBase [

	kernel := aKernel.
	memory := aByteArray.
	stackPointer := anAddress.
	dataBase := aBase.
	threadPointer := 0.
	jumps := Dictionary new.
	functionTable := self class functionSelectors
]

{ #category : 'initialization' }
LPUserProgram >> setMemory: aByteArray stackPointer: anAddress [
	"I am a copy of another thread and become one that has not run yet."

	memory := aByteArray.
	stackPointer := anAddress.
	jumps := Dictionary new
]

{ #category : 'errors' }
LPUserProgram >> tellKernel: aFault [
	"The program did what faultOf:from:selector:arguments: says. Comes back only when the
	program had a handler for the signal, and then after the handler. The stack pointer may
	have left the memory, downwards too, and is an address to the kernel like any other."

	kernel
		fn_pharo_user_fault: (stackPointer bitAnd: 16rFFFFFFFF)
		_: aFault first
		_: aFault second.
	self runSignalHandlers
]

{ #category : 'running' }
LPUserProgram >> start [
	"Call _start with the address of argc, which is where the kernel left the stack pointer.
	_start does not return: the program ends with the exit system call."

	kernel userCode: self.
	^ self perform: (self class selectorOf: '_start') with: stackPointer
]

{ #category : 'running' }
LPUserProgram >> startThread [
	"The task of a clone with a stack of its own starts here, on its way out of the system
	call. The word at the stack pointer is the number of a function, which gets the stack
	pointer as its argument, like _start; the C library's __clone puts it there. The
	function does not return: the thread ends with the exit system call.

	Signals may be waiting already; their handlers run first. Until the function is called
	the task counts as running the kernel's code, where an error would stop the machine, so
	what the program passed is checked."

	| top selector |
	top := stackPointer.
	self runSignalHandlers.
	stackPointer := top.
	[
	selector := (top between: 4096 and: memory size - 4)
		            ifTrue: [ functionTable at: (memory uint32AtOffset: top) ifAbsent: [ nil ] ]
		            ifFalse: [ nil ].
	selector isNil or: [ selector numArgs ~= 1 ] ] whileTrue: [
		self tellKernel: {
				0.
				top }.
		stackPointer := top ].
	kernel userCode: self.
	^ self perform: selector with: top
]

{ #category : 'instance creation' }
LPUserProgram >> threadIn: aByteArray stackPointer: anAddress [
	"Another thread of my program: in aByteArray, which is my memory or a copy of it, and on
	a stack of its own, whose top is anAddress. It has my threadPointer until it gets one of
	its own."

	^ self copy setMemory: aByteArray stackPointer: anAddress
]
