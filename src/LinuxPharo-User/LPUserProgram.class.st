"
I am a user program of the Linux that runs in this image. The C functions of one executable are methods of one of my subclasses (the class is the program's text), and an instance is one thread of a process that runs it.

- memory: the linear memory of the kernel. A user program has no memory of its own: its variables and its stack are in ranges of the kernel's memory that the kernel allocated when the program was started.
- stackPointer: the top of this thread's own C stack, a range the kernel allocated.
- functionTable: the selectors of this program's functions. A function pointer of a user program is a number in this table, not in the kernel's.
- kernel: what answers system calls. The kernel machine, or an LPFakeKernel.
- threadPointer: the value the C library keeps per thread (its thread control block).

My class side holds what a loader needs to start the program: where its variables were placed (dataBase), their initial contents (initialMemory, from dataBase on) and the size of that range.

What a program asks of the machine it declares as C functions without a body:

	long __pharo_syscall(long nr, long a0, long a1, long a2, long a3, long a4, long a5);
	unsigned long __pharo_get_tp(void);
	void __pharo_set_tp(unsigned long tp);

A system call is therefore a message: the translated call sends fn___pharo_syscall:_:_:_:_:_:_: to me, and I send fn_pharo_syscall:_:_:_:_:_:_:_: to the kernel with my stack pointer in front. In the real kernel that selector is the C function pharo_syscall() of arch/pharo.

The program starts in the C function _start(long *sp). Its one argument is the address of argc; argv, envp and the auxiliary vector follow it, as on every Linux.
"
Class {
	#name : 'LPUserProgram',
	#superclass : 'L2PMachine',
	#instVars : [
		'kernel',
		'threadPointer'
	],
	#classInstVars : [
		'dataBase'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'accessing' }
LPUserProgram class >> dataBase [
	"The address the program's variables were placed at when it was translated."

	^ dataBase
]

{ #category : 'accessing' }
LPUserProgram class >> dataBase: anAddress [

	dataBase := anAddress
]

{ #category : 'accessing' }
LPUserProgram class >> dataSize [
	"The size in bytes of the range the program's variables need, initialized or not."

	^ initialMemory size
]

{ #category : 'instance creation' }
LPUserProgram class >> on: aKernel memory: aByteArray stackPointer: anAddress [
	"A thread of this program in aByteArray, the kernel's linear memory. The range from
	dataBase on must be free for the program's variables; they are written there."

	^ self basicNew setKernel: aKernel memory: aByteArray stackPointer: anAddress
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
	thread's stack and in this object until it starts another program or exits."

	| saved result |
	saved := stackPointer.
	result := kernel fn_pharo_syscall: saved _: aNumber _: a0 _: a1 _: a2 _: a3 _: a4 _: a5.
	stackPointer := saved.
	^ result
]

{ #category : 'accessing' }
LPUserProgram >> kernel [

	^ kernel
]

{ #category : 'initialization' }
LPUserProgram >> setKernel: aKernel memory: aByteArray stackPointer: anAddress [

	| image |
	kernel := aKernel.
	memory := aByteArray.
	stackPointer := anAddress.
	threadPointer := 0.
	functionTable := self class functionSelectors.
	image := self class initialMemory.
	memory replaceFrom: self class dataBase + 1 to: self class dataBase + image size with: image startingAt: 1
]

{ #category : 'running' }
LPUserProgram >> start [
	"Call _start with the address of argc, which is where the kernel left the stack pointer.
	_start does not return: the program ends with the exit system call."

	^ self perform: (self class selectorOf: '_start') with: stackPointer
]
