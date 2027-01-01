"
I am a user program of the Linux that runs in this image. The C functions of one executable are methods of one of my subclasses (the class is the program's text), and an instance is one thread of a process that runs it.

- memory: the memory of my process, a ByteArray that the kernel's memory is no part of (LPUserMemory; in an LPFakeKernel, that stand-in's one memory). My variables and my stack are at addresses the kernel chose when the program was started, the same in every process.
- stackPointer: the top of this thread's own C stack, a range the kernel chose.
- functionTable: the selectors of this program's functions. A function pointer of a user program is a number in this table, not in the kernel's.
- kernel: what answers system calls. The kernel machine, or an LPFakeKernel.
- threadPointer: the value the C library keeps per thread (its thread control block).
- jumps: what __pharo_setjmp remembered, by the address of the C library's buffer.

- dataBase (from L2PMachine): how far this process's variables are from where the program was laid out. The methods of a program hold no address of a variable: they add dataBase to the address the variable was laid out at. One class therefore serves every process that runs the program, wherever the kernel put its variables, and what the JIT made of the methods serves them all.

My class side is what a loader needs. translate: makes the class, once for a program. Its dataSize and dataAlignment say what memory the variables take, before anyone has decided where they go; placeDataIn:at: writes their initial contents at the address the kernel chose, adjusts the words in them that hold addresses of variables, and answers the dataBase of the process.

	programClass := LPUserProgram translate: (L2PBitcodeReader readFile: 'init').
	base := programClass placeDataIn: memory at: 16r20000.
	(programClass on: kernel memory: memory stackPointer: sp dataBase: base) start

What a program asks of the machine it declares as C functions without a body:

	long __pharo_syscall(long nr, long a0, long a1, long a2, long a3, long a4, long a5);
	unsigned long __pharo_get_tp(void);
	void __pharo_set_tp(unsigned long tp);
	long __pharo_setjmp(void *env);
	void __pharo_longjmp(void *env, long value);

A system call is therefore a message: the translated call sends fn___pharo_syscall:_:_:_:_:_:_: to me, and I send fn_pharo_syscall:_:_:_:_:_:_:_: to the kernel with my stack pointer in front. In the real kernel that selector is the C function pharo_syscall() of arch/pharo. When the call is back I ask the kernel for signal frames (fn_pharo_signal_frame, the C function pharo_signal_frame()) and run their handlers as ordinary calls on top of what was running.

The kernel machine has to know whether my task runs the program's code or the kernel's, because an interrupt reaches the two differently. I say userCode: self whenever translated code of the program is about to run (before _start, when a system call is back, before a signal handler) and userCode: nil before I call the kernel. While the mark is set and an interrupt is pending, the machine sends me interruptedInUserCode on top of whatever the program is doing, which is how a program that loops without a system call is made to give way, and gets its signals.

setjmp and longjmp. A function's state is a context, not bytes in memory, so the C library's setjmp cannot save it; it calls __pharo_setjmp, and I remember the context that called the library's function: where it stood and what its temporaries and its stack held. __pharo_longjmp puts that back and lets that context go on as if the library's function had returned the value. I find the context by how far it is from the bottom of the program's calls, not by identity, so that a child made by vfork, which runs in a copy of the calls, finds its own.

The program starts in the C function _start(long *sp). Its one argument is the address of argc; argv, envp and the auxiliary vector follow it, as on every Linux.
"
Class {
	#name : 'LPUserProgram',
	#superclass : 'L2PMachine',
	#instVars : [
		'kernel',
		'threadPointer',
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
	`ignore` (SIG_DFL, SIG_IGN). A function that cannot be translated stops the machine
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
	"The contexts of my program's calls from aContext down to the one that called _start,
	which is last."

	| contexts context bottom |
	bottom := LPUserProgram >> #start.
	contexts := OrderedCollection new.
	context := aContext.
	[
	contexts add: context.
	context method == bottom ] whileFalse: [ context := context sender ].
	^ contexts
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
	Variables the program keeps in memory are as they are now, as on every machine."

	| record contexts target |
	record := jumps at: anAddress ifAbsent: [ ^ self error: 'longjmp with a buffer that setjmp has not filled' ].
	contexts := self callsBelow: thisContext.
	target := contexts at: contexts size - (record at: 1) ifAbsent: [ nil ].
	(target notNil and: [ target method == (record at: 2) ]) ifFalse: [
		^ self error: 'longjmp to a function that has returned' ].
	target pc: (record at: 3).
	target stackp: (record at: 4) size.
	(record at: 4) doWithIndex: [ :each :index | target at: index put: each ].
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

	| caller |
	caller := thisContext sender sender.
	jumps at: anAddress put: {
			(self callsBelow: caller) size - 1.
			caller method.
			caller pc.
			((1 to: caller stackPtr) collect: [ :index | caller at: index ]).
			stackPointer }.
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
	ERESTARTSYS or ERESTARTNOINTR only in that case; user code never sees them."

	| saved result |
	saved := stackPointer.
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
LPUserProgram >> interruptedInUserCode [
	"Sent by the kernel machine on top of whatever my program was doing, when an interrupt
	is pending and the program is not in a system call. The kernel takes the interrupt
	(pharo_user_interrupt() of arch/pharo), may let another task run in between, and may
	have signals for me on the way back. The machine has cleared the mark of user code and
	sets it again when this returns."

	| saved |
	saved := stackPointer.
	kernel fn_pharo_user_interrupt: saved.
	stackPointer := saved.
	self runSignalHandlers.
	stackPointer := saved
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
		stackPointer := frame.
		selector := functionTable at: (memory uint32AtOffset: frame).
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

{ #category : 'running' }
LPUserProgram >> start [
	"Call _start with the address of argc, which is where the kernel left the stack pointer.
	_start does not return: the program ends with the exit system call."

	kernel userCode: self.
	^ self perform: (self class selectorOf: '_start') with: stackPointer
]
