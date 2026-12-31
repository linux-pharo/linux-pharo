"
I am a user program of the Linux that runs in this image. The C functions of one executable are methods of one of my subclasses (the class is the program's text), and an instance is one thread of a process that runs it.

- memory: the linear memory of the kernel. A user program has no memory of its own: its variables and its stack are in ranges of the kernel's memory that the kernel allocated when the program was started.
- stackPointer: the top of this thread's own C stack, a range the kernel allocated.
- functionTable: the selectors of this program's functions. A function pointer of a user program is a number in this table, not in the kernel's.
- kernel: what answers system calls. The kernel machine, or an LPFakeKernel.
- threadPointer: the value the C library keeps per thread (its thread control block).

My class side is what a loader needs. roomFor: says how much memory a program's variables take, before anyone has decided where they go. translate:at: makes the class once the address is known: the translated methods hold absolute addresses, so a class serves the processes whose variables are at that address. placeIn: writes the variables' initial contents there.

	programClass := LPUserProgram translate: (L2PBitcodeReader readFile: 'init') at: 16r20000.
	programClass placeIn: memory.
	(programClass on: kernel memory: memory stackPointer: sp) start

What a program asks of the machine it declares as C functions without a body:

	long __pharo_syscall(long nr, long a0, long a1, long a2, long a3, long a4, long a5);
	unsigned long __pharo_get_tp(void);
	void __pharo_set_tp(unsigned long tp);

A system call is therefore a message: the translated call sends fn___pharo_syscall:_:_:_:_:_:_: to me, and I send fn_pharo_syscall:_:_:_:_:_:_:_: to the kernel with my stack pointer in front. In the real kernel that selector is the C function pharo_syscall() of arch/pharo. When the call is back I ask the kernel for signal frames (fn_pharo_signal_frame, the C function pharo_signal_frame()) and run their handlers as ordinary calls on top of what was running.

The program starts in the C function _start(long *sp). Its one argument is the address of argc; argv, envp and the auxiliary vector follow it, as on every Linux.
"
Class {
	#name : 'LPUserProgram',
	#superclass : 'L2PMachine',
	#instVars : [
		'kernel',
		'threadPointer'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'instance creation' }
LPUserProgram class >> on: aKernel memory: aByteArray stackPointer: anAddress [
	"A thread of this program in aByteArray, the kernel's linear memory. The program's
	variables are already there (placeIn:)."

	^ self basicNew setKernel: aKernel memory: aByteArray stackPointer: anAddress
]

{ #category : 'loading' }
LPUserProgram class >> placeIn: aByteArray [
	"Write the initial contents of the program's variables where this class was translated
	for. The range must be zeros, as memory the kernel has just allocated is: the
	variables without initial contents are not written."

	aByteArray
		replaceFrom: self initialMemoryAddress + 1
		to: self initialMemoryAddress + initialMemory size
		with: initialMemory
		startingAt: 1
]

{ #category : 'translating' }
LPUserProgram class >> roomFor: aModule [
	"What memory the variables of aModule need, without translating anything: the size in
	bytes, initialized or not, and the alignment of the first one."

	| compiler |
	compiler := self translator.
	compiler
		firstDataAddress: 0;
		layOut: aModule.
	^ {
		  compiler dataEnd.
		  compiler dataAlignment }
]

{ #category : 'translating' }
LPUserProgram class >> translate: aModule at: anAddress [
	"The class of the program aModule with its variables from anAddress on, a multiple of
	the alignment roomFor: answered."

	^ self translator
		  firstDataAddress: anAddress;
		  compile: aModule
]

{ #category : 'translating' }
LPUserProgram class >> translator [
	"A translator set up for a user program. Function numbers start at 2: a program hands
	function pointers to the kernel as signal handlers, where 0 and 1 mean `default` and
	`ignore` (SIG_DFL, SIG_IGN). A function that cannot be translated stops the machine
	when it is called, not the loading of the program.

	Not called compiler: that is what the system asks a class for to compile its methods."

	^ L2PModuleCompiler new
		  machineSuperclass: self;
		  firstFunctionNumber: 2;
		  stubUnsupported: true;
		  yourself
]

{ #category : 'system calls' }
LPUserProgram >> fn___pharo_get_tp [
	"unsigned long __pharo_get_tp(void)"

	^ threadPointer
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
	[
	result := kernel fn_pharo_syscall: saved _: aNumber _: a0 _: a1 _: a2 _: a3 _: a4 _: a5.
	stackPointer := saved.
	self runSignalHandlers.
	stackPointer := saved.
	result = 16rFFFFFE00 or: [ result = 16rFFFFFDFF ] ] whileTrue.
	^ result
]

{ #category : 'accessing' }
LPUserProgram >> kernel [

	^ kernel
]

{ #category : 'system calls' }
LPUserProgram >> runSignalHandlers [
	"Call the handler of every signal frame the kernel has written to my stack, then tell
	the kernel that the handler is done (rt_sigreturn, number 139, with the stack pointer at
	the frame). A frame starts with four words: the handler, a number in my function table,
	and its three arguments (the signal, siginfo, ucontext). The handler gets as many of
	them as the C function takes, so the C library needs no trampoline."

	| frame selector |
	[ (frame := kernel fn_pharo_signal_frame) = 0 ] whileFalse: [
		stackPointer := frame.
		selector := functionTable at: (memory uint32AtOffset: frame).
		self perform: selector withArguments: ((1 to: selector numArgs) collect: [ :index |
				 index <= 3
					 ifTrue: [ memory uint32AtOffset: frame + (index * 4) ]
					 ifFalse: [ 0 ] ]).
		stackPointer := frame.
		kernel fn_pharo_syscall: frame _: 139 _: 0 _: 0 _: 0 _: 0 _: 0 _: 0 ]
]

{ #category : 'initialization' }
LPUserProgram >> setKernel: aKernel memory: aByteArray stackPointer: anAddress [

	kernel := aKernel.
	memory := aByteArray.
	stackPointer := anAddress.
	threadPointer := 0.
	functionTable := self class functionSelectors
]

{ #category : 'running' }
LPUserProgram >> start [
	"Call _start with the address of argc, which is where the kernel left the stack pointer.
	_start does not return: the program ends with the exit system call."

	^ self perform: (self class selectorOf: '_start') with: stackPointer
]
