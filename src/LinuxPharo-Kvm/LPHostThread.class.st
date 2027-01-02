"
I am a thread of the operating system that makes system calls while the image goes on: the Smalltalk process that asks me waits for the answer, every other one runs. KVM_RUN needs that, because it returns when the guest stops, which may be never.

I am a worker of Pharo's threaded FFI. What I call is not a function of the C library but a few instructions of my own that make the system call and return what the kernel answers: the result, or the negative number of the error. The C library would put the error into errno, and by the time the image could read that it says something else: the worker signals a semaphore after every call, for which the VM calls fsync on a pipe, and that fails with EINVAL.

No signal is delivered to my thread. One that is sent to it alone (kick) stays pending, and a guest that runs with runSignalMask stops for it.

	thread := LPHostThread started.
	thread open: '/dev/kvm'.
	thread release

On Linux, x86_64 and aarch64.
"
Class {
	#name : 'LPHostThread',
	#superclass : 'Object',
	#instVars : [
		'worker',
		'identifier',
		'session'
	],
	#classInstVars : [
		'function',
		'functionSession'
	],
	#category : 'LinuxPharo-Kvm',
	#package : 'LinuxPharo-Kvm'
}

{ #category : 'memory' }
LPHostThread class >> addressOf: aPinnedObject [
	"The address of its first byte, an Integer. The caller has to hold on to the object."

	^ (PointerUtils oopForObject: aPinnedObject) asInteger
]

{ #category : 'memory' }
LPHostThread class >> copy: aNumberOfBytes from: anAddress to: anotherAddress [
	"From one place of this process's memory to another. Nothing is checked here."

	aNumberOfBytes = 0 ifTrue: [ ^ self ].
	self
		primitiveCopyFrom: (ExternalAddress fromAddress: anAddress)
		to: (ExternalAddress fromAddress: anotherAddress)
		size: aNumberOfBytes
]

{ #category : 'private' }
LPHostThread class >> isArm [

	^ (Smalltalk vm getSystemAttribute: 1003) = 'aarch64'
]

{ #category : 'signals' }
LPHostThread class >> kickSignal [
	"SIGUSR1"

	^ 10
]

{ #category : 'private' }
LPHostThread class >> libraryCall: aName with: anArray [
	"Call a function of the C library whose arguments and result all have 64 bits or may be
	passed as if they had, in the VM's own thread."

	| callee |
	callee := TFExternalFunction
		          name: aName
		          moduleName: nil
		          parameterTypes: (anArray collect: [ :each | TFBasicType slong ])
		          returnType: TFBasicType slong.
	^ TFSameThreadRunner uniqueInstance invokeFunction: callee withArguments: anArray
]

{ #category : 'private' }
LPHostThread class >> machineCode [
	"long call(long number, long a, long b, long c, long d, long e, long f): the kernel takes
	the number and the arguments in other registers than a C function does."

	^ self isArm
		  ifTrue: [ "mov x8,x0; mov x0,x1; mov x1,x2; mov x2,x3; mov x3,x4; mov x4,x5; mov x5,x6; svc 0; ret"
			  #[ 16rE8 16r03 16r00 16rAA 16rE0 16r03 16r01 16rAA 16rE1 16r03 16r02 16rAA 16rE2 16r03 16r03 16rAA 16rE3 16r03 16r04 16rAA
			  16rE4 16r03 16r05 16rAA 16rE5 16r03 16r06 16rAA 16r01 16r00 16r00 16rD4 16rC0 16r03 16r5F 16rD6 ] ]
		  ifFalse: [ "mov rax,rdi; mov rdi,rsi; mov rsi,rdx; mov rdx,rcx; mov r10,r8; mov r8,r9; mov r9,[rsp+8]; syscall; ret"
			  #[ 16r48 16r89 16rF8 16r48 16r89 16rF7 16r48 16r89 16rD6 16r48 16r89 16rCA 16r4D 16r89 16rC2 16r4D 16r89 16rC8
			  16r4C 16r8B 16r4C 16r24 16r08 16r0F 16r05 16rC3 ] ]
]

{ #category : 'private' }
LPHostThread class >> makeFunction [
	"Put the machine code into a page that is then only read and executed. The kernel makes
	the instruction cache see it when it allows the page to be executed."

	| page code |
	code := self machineCode.
	code := (ByteArray newPinned: code size)
		        replaceFrom: 1 to: code size with: code startingAt: 1;
		        yourself.
	"PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS"
	page := self libraryCall: 'mmap' with: #( 0 4096 3 16r22 -1 0 ).
	page = -1 ifTrue: [ ^ self error: 'No page for machine code' ].
	self copy: code size from: (self addressOf: code) to: page.
	(self libraryCall: 'mprotect' with: { page. 4096. 5 }) = 0 ifFalse: [
		^ self error: 'The host does not let this process make a page of code' ].
	^ TFExternalFunction
		  fromAddress: (ExternalAddress fromAddress: page)
		  definition: (TFFunctionDefinition
				   parameterTypes: (Array new: 7 withAll: TFBasicType slong)
				   returnType: TFBasicType slong)
]

{ #category : 'private' }
LPHostThread class >> primitiveCopyFrom: anAddress to: anotherAddress size: aNumberOfBytes [

	<primitive: 'primitiveCopyFromTo'>
	^ self primitiveFailed
]

{ #category : 'instance creation' }
LPHostThread class >> started [

	^ self new
		  start;
		  yourself
]

{ #category : 'accessing' }
LPHostThread class >> systemCall [
	"The function that makes a system call, for this session of the image."

	functionSession == Smalltalk session ifTrue: [ ^ function ].
	function := self makeFunction.
	functionSession := Smalltalk session.
	^ function
]

{ #category : 'private' }
LPHostThread >> call: numbers with: anArray [
	"Make a system call in my thread. numbers: what it is called on x86_64 and on aarch64."

	^ worker
		  invokeFunction: self class systemCall
		  withArguments: (self number: numbers with: anArray)
]

{ #category : 'system calls' }
LPHostThread >> close: aDescriptor [

	^ self call: #( 3 57 ) with: { aDescriptor }
]

{ #category : 'signals' }
LPHostThread >> forgetKick [
	"Take the signal that kick sent, if it is still pending: rt_sigtimedwait, without waiting."

	| set noTime |
	set := self signalSet: { self class kickSignal }.
	noTime := ByteArray newPinned: 16.
	^ self call: #( 128 137 ) with: {
			  (self class addressOf: set).
			  0.
			  (self class addressOf: noTime).
			  8 }
]

{ #category : 'system calls' }
LPHostThread >> ioctl: aDescriptor request: anInteger with: aNumber [
	"aNumber is the argument itself or an address."

	^ self call: #( 16 29 ) with: {
			  aDescriptor.
			  anInteger.
			  aNumber }
]

{ #category : 'testing' }
LPHostThread >> isOfThisSession [
	"Whether I was started since the image was. In another session my
	thread and the files it opened are gone."

	^ session == Smalltalk session
]

{ #category : 'signals' }
LPHostThread >> kick [
	"Make the guest that runs in my thread stop, or not start: tgkill. To be sent by another
	process than the one that waits for me; the VM's own thread makes the call."

	^ TFSameThreadRunner uniqueInstance
		  invokeFunction: self class systemCall
		  withArguments: (self number: #( 234 131 ) with: {
					   identifier first.
					   identifier second.
					   self class kickSignal })
]

{ #category : 'system calls' }
LPHostThread >> map: aNumberOfBytes of: aDescriptor [
	"Map the beginning of the file, to read and to write, shared. Answer the address."

	^ self call: #( 9 222 ) with: {
			  0.
			  aNumberOfBytes.
			  3.
			  1.
			  aDescriptor.
			  0 }
]

{ #category : 'private' }
LPHostThread >> number: numbers with: anArray [
	"The seven arguments of systemCall."

	| arguments |
	arguments := Array new: 7 withAll: 0.
	arguments at: 1 put: (self class isArm
			 ifTrue: [ numbers second ]
			 ifFalse: [ numbers first ]).
	arguments replaceFrom: 2 to: anArray size + 1 with: anArray startingAt: 1.
	^ arguments
]

{ #category : 'system calls' }
LPHostThread >> open: aPath [
	"openat: to read and to write, and not for programs that this process starts."

	| name |
	name := ByteArray newPinned: aPath size + 1.
	name replaceFrom: 1 to: aPath size with: aPath asByteArray startingAt: 1.
	^ self call: #( 257 56 ) with: {
			  -100.
			  (self class addressOf: name).
			  8r2000002.
			  0 }
]

{ #category : 'initialization' }
LPHostThread >> release [
	"The thread ends when what it is doing has ended."

	worker ifNil: [ ^ self ].
	self isOfThisSession ifTrue: [ worker release ].
	worker := nil
]

{ #category : 'signals' }
LPHostThread >> runSignalMask [
	"What KVM_SET_SIGNAL_MASK takes so that only kick stops the guest: the length of the
	kernel's set of signals and then the set of those that wait, all but one."

	| mask |
	mask := ByteArray newPinned: 12.
	mask uint32AtOffset: 0 put: 8.
	mask
		replaceFrom: 5
		to: 12
		with: ((self signalSet: { self class kickSignal }) collect: [ :each | each bitXor: 255 ])
		startingAt: 1.
	^ mask
]

{ #category : 'private' }
LPHostThread >> signalSet: signals [
	"A pinned set of signals as the kernel keeps it: 64 bits."

	| set |
	set := ByteArray newPinned: 8.
	signals do: [ :each |
		| index |
		index := each - 1 // 8 + 1.
		set at: index put: ((set at: index) bitOr: (1 bitShift: each - 1 \\ 8)) ].
	^ set
]

{ #category : 'initialization' }
LPHostThread >> start [
	"Start the thread, in which every signal waits from now on: rt_sigprocmask. Ask who it
	is, for kick: getpid, gettid."

	| all |
	session := Smalltalk session.
	worker := TFWorker new.
	all := ByteArray newPinned: 8.
	all atAllPut: 255.
	self call: #( 14 135 ) with: {
			0.
			(self class addressOf: all).
			0.
			8 }.
	identifier := {
		              (self call: #( 39 172 ) with: #(  )).
		              (self call: #( 186 178 ) with: #(  )) }
]

{ #category : 'system calls' }
LPHostThread >> unmap: anAddress size: aNumberOfBytes [

	^ self call: #( 11 215 ) with: {
			  anAddress.
			  aNumberOfBytes }
]
