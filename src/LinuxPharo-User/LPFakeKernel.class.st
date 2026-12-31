"
I stand in for the kernel so that a user program can be tried without one. I own a linear memory, load one program into it the way the kernel's loader does (through an LPProgramLoader; variables low, stack at the top with argc, argv, envp and the auxiliary vector), and answer the few system calls a small program makes. Everything else answers ENOSYS.

I answer the message the real kernel answers, fn_pharo_syscall:_:_:_:_:_:_:_: (the stack pointer, the number, six arguments), with the numbers of the kernel's generic system call table. Values are 32-bit and unsigned, as translated code keeps them: an error is 2^32 minus the error number.

	kernel := LPFakeKernel new.
	kernel load: 'init' asFileReference binaryReadStream upToEnd.
	status := kernel run: #( '/init' ) environment: #( 'HOME=/' )

- output: where file descriptors 1 and 2 go; the standard output unless set.
- trace: when true, every system call is written to the standard error with its result.
- dataAddress: where the program's variables go, rounded up to their alignment; above the first 64 KiB unless set.
- loader: the LPProgramLoader that is asked; one of my own unless set. Stand-ins that are given the same loader run the same file as instances of one class, each in its own memory and with its variables where it was told.

What I do not imitate: files, more than one process, signals (fn_pharo_signal_frame always answers that there is none). A program that needs those needs the kernel.
"
Class {
	#name : 'LPFakeKernel',
	#superclass : 'Object',
	#instVars : [
		'memory',
		'output',
		'trace',
		'programClass',
		'program',
		'heapEnd',
		'stackLimit',
		'loader',
		'handle',
		'dataAddress'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'instance creation' }
LPFakeKernel class >> new [

	^ self newWithMemory: 4 * 1024 * 1024
]

{ #category : 'instance creation' }
LPFakeKernel class >> newWithMemory: aSize [

	^ self basicNew setMemory: (ByteArray new: aSize)
]

{ #category : 'system calls' }
LPFakeKernel >> error: anErrorNumber [
	"A system call's result for an error, in the form translated code keeps a 32-bit value in."

	^ 16r100000000 - anErrorNumber
]

{ #category : 'system calls' }
LPFakeKernel >> fn_pharo_signal_frame [
	"unsigned long pharo_signal_frame(void): there are no signals here."

	^ 0
]

{ #category : 'system calls' }
LPFakeKernel >> fn_pharo_syscall: aStackPointer _: aNumber _: a0 _: a1 _: a2 _: a3 _: a4 _: a5 [
	"long pharo_syscall(unsigned long sp, long nr, long a0, long a1, long a2, long a3, long a4, long a5)"

	| result |
	result := self syscall: aNumber with: { a0. a1. a2. a3. a4. a5 }.
	trace ifTrue: [
		Stdio stderr
			nextPutAll: '[fake kernel] syscall ' , aNumber printString;
			nextPutAll: ({ a0. a1. a2. a3. a4. a5 } inject: '' into: [ :text :each | text , ' ' , each printString ]);
			nextPutAll: ' = ' , result printString;
			lf;
			flush ].
	^ result
]

{ #category : 'accessing' }
LPFakeKernel >> dataAddress: anAddress [
	"Where the variables of the program go, before load:."

	dataAddress := anAddress
]

{ #category : 'loading' }
LPFakeKernel >> load: aByteArray [
	"Load the program in aByteArray, the bytes of an executable file, the way the kernel's
	loader does: ask an LPProgramLoader what the program needs, choose where its variables
	go, and have them written there. They go above the first 64 KiB, which stay unused as
	in the kernel, unless dataAddress: said otherwise. Answer the program's class, or nil
	when the file is not a program."

	| room base |
	(self loader canLoad: aByteArray) ifFalse: [ ^ nil ].
	handle := self loader load: aByteArray.
	handle ifNil: [ ^ nil ].
	room := self loader roomOf: handle.
	base := (dataAddress ifNil: [ 16r10000 ]) + room second - 1 // room second * room second.
	programClass := self loader place: handle at: base in: memory.
	heapEnd := base + room first + 4095 // 4096 * 4096.
	^ programClass
]

{ #category : 'accessing' }
LPFakeKernel >> loader [

	^ loader ifNil: [ loader := LPProgramLoader new ]
]

{ #category : 'accessing' }
LPFakeKernel >> loader: aProgramLoader [

	loader := aProgramLoader
]

{ #category : 'accessing' }
LPFakeKernel >> memory [

	^ memory
]

{ #category : 'accessing' }
LPFakeKernel >> output [

	^ output ifNil: [ output := Stdio stdout ]
]

{ #category : 'accessing' }
LPFakeKernel >> output: aStream [

	output := aStream
]

{ #category : 'loading' }
LPFakeKernel >> pushArguments: arguments environment: environment [
	"Write what a new program finds on its stack and answer the address of argc. From the
	top of memory downwards: the strings, 16 random bytes, then the table

		argc, argv[0] ... argv[argc - 1], 0, envp[0] ... 0, auxiliary vector (pairs, ending with 0 0)

	at an address that is a multiple of 16. This is the layout of every Linux; the kernel's
	loader for this machine writes the same."

	| top put random auxiliary words table |
	top := memory size.
	put := [ :string |
	       | bytes |
	       bytes := string asByteArray , #[ 0 ].
	       top := top - bytes size.
	       memory replaceFrom: top + 1 to: top + bytes size with: bytes startingAt: 1.
	       top ].
	words := OrderedCollection new.
	words add: arguments size.
	words addAll: (arguments collect: [ :each | put value: each ]).
	words add: 0.
	words addAll: (environment collect: [ :each | put value: each ]).
	words add: 0.
	top := top - 16.
	random := top.
	1 to: 16 do: [ :index | memory at: random + index put: (256 atRandom - 1) ].
	"AT_PAGESZ, AT_UID, AT_EUID, AT_GID, AT_EGID, AT_SECURE, AT_RANDOM, AT_NULL"
	auxiliary := { 6. 4096. 11. 0. 12. 0. 13. 0. 14. 0. 23. 0. 25. random. 0. 0 }.
	words addAll: auxiliary.
	table := top - (words size * 4) // 16 * 16.
	words doWithIndex: [ :each :index | memory uint32AtOffset: table + (index - 1 * 4) put: each ].
	^ table
]

{ #category : 'running' }
LPFakeKernel >> run: arguments environment: environment [
	"Start the loaded program and answer its exit status; nil when _start returned, which
	a program must not do."

	| stack |
	stack := self pushArguments: arguments environment: environment.
	stackLimit := stack - (256 * 1024).
	program := self loader
		           threadOf: handle
		           kernel: self
		           memory: memory
		           stackPointer: stack.
	^ [
	  program start.
	  nil ]
		  on: LPProgramExited
		  do: [ :exited | exited return: exited code ]
]

{ #category : 'initialization' }
LPFakeKernel >> setMemory: aByteArray [

	memory := aByteArray.
	trace := false
]

{ #category : 'system calls' }
LPFakeKernel >> syscall: aNumber with: arguments [
	"The numbers are those of the kernel's generic table (include/uapi/asm-generic/unistd.h)."

	aNumber = 64 ifTrue: [ ^ self write: arguments first from: arguments second size: arguments third ].
	aNumber = 66 ifTrue: [ ^ self writeVector: arguments first from: arguments second count: arguments third ].
	(aNumber = 93 or: [ aNumber = 94 ]) ifTrue: [
		^ LPProgramExited new
			  code: (arguments first bitAnd: 16rFF);
			  signal ].
	"set_tid_address: the thread's number"
	aNumber = 96 ifTrue: [ ^ 1 ].
	"ioctl: nothing here is a terminal (ENOTTY)"
	aNumber = 29 ifTrue: [ ^ self error: 25 ].
	"brk: the break never moves, so a C library falls back to mmap"
	aNumber = 214 ifTrue: [ ^ heapEnd ].
	aNumber = 222 ifTrue: [ ^ self mapAnonymous: arguments second ].
	"munmap: the memory is not reused"
	aNumber = 215 ifTrue: [ ^ 0 ].
	"ENOSYS"
	^ self error: 38
]

{ #category : 'system calls' }
LPFakeKernel >> mapAnonymous: aSize [
	"mmap of anonymous memory: the next free pages above the program's variables. They were
	never written, so they are zero."

	| address |
	address := heapEnd.
	heapEnd := heapEnd + (aSize + 4095 // 4096 * 4096).
	heapEnd > stackLimit ifTrue: [
		heapEnd := address.
		"ENOMEM"
		^ self error: 12 ].
	^ address
]

{ #category : 'accessing' }
LPFakeKernel >> trace: aBoolean [

	trace := aBoolean
]

{ #category : 'system calls' }
LPFakeKernel >> userCode: aProgramOrNil [
	"The program says whether its own code runs or the kernel's (LPMachine>>userCode:).
	Nothing here interrupts a program, so there is nothing to remember."

	
]

{ #category : 'system calls' }
LPFakeKernel >> write: aDescriptor from: anAddress size: aSize [

	(aDescriptor = 1 or: [ aDescriptor = 2 ]) ifFalse: [ "EBADF" ^ self error: 9 ].
	self output
		nextPutAll: (memory copyFrom: anAddress + 1 to: anAddress + aSize) asString;
		flush.
	^ aSize
]

{ #category : 'system calls' }
LPFakeKernel >> writeVector: aDescriptor from: anAddress count: aCount [
	"writev: aCount pairs of an address and a length."

	| total |
	total := 0.
	0 to: aCount - 1 do: [ :index |
		| result |
		result := self
			          write: aDescriptor
			          from: (memory uint32AtOffset: anAddress + (index * 8))
			          size: (memory uint32AtOffset: anAddress + (index * 8) + 4).
		result > 16r7FFFFFFF ifTrue: [ ^ result ].
		total := total + result ].
	^ total
]
