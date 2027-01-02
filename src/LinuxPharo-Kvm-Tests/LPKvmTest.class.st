"
I run small guests on the host's /dev/kvm, without any Linux in the image, and check what a program must not be able to do. Where the host has no /dev/kvm, or does not let this process open it, the tests that need a guest are skipped.

The memory that stands for a program's: structures at 4096, the guest's page at 8192, the copy of struct kvm_run from 16384 on. The guest sees its page at 4096 and starts there in 16-bit mode.
"
Class {
	#name : 'LPKvmTest',
	#superclass : 'TestCase',
	#instVars : [
		'memory',
		'system',
		'guest',
		'processor'
	],
	#category : 'LinuxPharo-Kvm-Tests',
	#package : 'LinuxPharo-Kvm-Tests'
}

{ #category : 'private' }
LPKvmTest >> exitReason [

	^ memory bytes uint32AtOffset: 16384 + 8
]

{ #category : 'private' }
LPKvmTest >> guestRunning: code [
	"A guest with one processor that is about to run code."

	| bytes |
	bytes := memory bytes.
	guest := system createGuest: 0.
	self deny: guest isInteger.
	bytes replaceFrom: 8193 to: 8192 + code size with: code startingAt: 1.
	self assert: (self setSlot: 0 at: 4096 size: 4096 from: 8192) equals: 0.
	processor := guest createProcessor: 0.
	self deny: processor isInteger.
	self assert: (processor mapAt: 16384 size: 12288) equals: 0.
	self assert: (processor ioctl: 16r8138AE83 with: 4096) equals: 0.
	"cs: base 0, selector 0"
	bytes uint64AtOffset: 4096 put: 0.
	bytes uint16AtOffset: 4096 + 12 put: 0.
	self assert: (processor ioctl: 16r4138AE84 with: 4096) equals: 0.
	bytes from: 4097 to: 4096 + 144 put: 0.
	bytes uint64AtOffset: 4096 + 128 put: 4096. "rip"
	bytes uint64AtOffset: 4096 + 136 put: 2. "rflags"
	self assert: (processor ioctl: 16r4090AE82 with: 4096) equals: 0
]

{ #category : 'private' }
LPKvmTest >> helloCode [
	"mov dx, 0x3f8; mov si, text; cld; next: lodsb; or al, al; jz end; out dx, al;
	jmp next; end: hlt; text: ... 0. The addresses are those of the guest."

	^ #[ 16rBA 16rF8 16r03 16rBE 16r11 16r10 16rFC 16rAC 16r08 16rC0 16r74 16r03 16rEE 16rEB 16rF8 16rF4 16r90 ]
	  , 'Hello from a guest' asByteArray , #[ 10 0 ]
]

{ #category : 'private' }
LPKvmTest >> needHost [

	system := LPKvmSystem openOn: memory.
	system isInteger ifTrue: [
		| error |
		error := system.
		system := nil.
		self skip: 'the host answers ' , error printString , ' for /dev/kvm' ]
]

{ #category : 'private' }
LPKvmTest >> outputOfGuest [
	"Run until it halts; answer what it wrote to port 0x3f8."

	^ String streamContents: [ :stream |
		  [
		  self assert: processor run equals: 0.
		  self exitReason = 2 ] whileTrue: [
			  self assert: (memory bytes uint16AtOffset: 16384 + 34) equals: 16r3F8.
			  stream nextPut: (memory bytes at: 16384 + (memory bytes uint64AtOffset: 16384 + 40) + 1) asCharacter ].
		  self assert: self exitReason equals: 5 ]
]

{ #category : 'private' }
LPKvmTest >> setSlot: aNumber at: guestAddress size: aSize from: anAddress [

	| bytes |
	bytes := memory bytes.
	bytes
		uint32AtOffset: 4096 put: aNumber;
		uint32AtOffset: 4100 put: 0;
		uint64AtOffset: 4104 put: guestAddress;
		uint64AtOffset: 4112 put: aSize;
		uint64AtOffset: 4120 put: anAddress.
	^ guest ioctl: 16r4020AE46 with: 4096
]

{ #category : 'running' }
LPKvmTest >> setUp [

	super setUp.
	memory := LPPinnedMemory new: 65536
]

{ #category : 'running' }
LPKvmTest >> tearDown [

	processor ifNotNil: [ processor isInteger ifFalse: [ processor stop ] ].
	guest ifNotNil: [ guest isInteger ifFalse: [ guest close ] ].
	system ifNotNil: [ system close ].
	super tearDown
]

{ #category : 'tests' }
LPKvmTest >> testAThreadAnswersTheErrorOfTheHost [

	| thread |
	thread := LPHostThread started.
	self assert: (thread open: '/no/such/file') equals: -2.
	self assert: (thread close: 9999) equals: -9.
	self assert: (thread open: '/dev/null') > 2.
	thread release
]

{ #category : 'tests' }
LPKvmTest >> testAlignedMemory [

	#( 4096 65536 1000000 5000000 ) do: [ :size |
		| bytes |
		bytes := LPPinnedMemory bytes: size.
		self assert: bytes size >= size.
		self assert: (LPPinnedMemory isAligned: bytes).
		self assert: bytes isPinnedInMemory ]
]

{ #category : 'tests' }
LPKvmTest >> testHello [

	self needHost.
	self assert: (system ioctl: 16rAE00 with: 0) equals: 12.
	self guestRunning: self helloCode.
	self assert: self outputOfGuest equals: 'Hello from a guest' , String lf
]

{ #category : 'tests' }
LPKvmTest >> testInterruptRoutingAndCoalescing [
	"One route, of interrupt 3 to pin 3 of the first PIC, then a count that leaves the
	memory. Coalescing is accepted and capabilities say where its ring would be."

	| end |
	self needHost.
	guest := system createGuest: 0.
	self assert: (guest ioctl: 16rAE60 with: 0) equals: 0.
	self assert: (guest extension: 25) > 0.
	self assert: (guest extension: 15) equals: 2.
	memory bytes
		uint32AtOffset: 8192 put: 1;
		uint32AtOffset: 8200 put: 3;
		uint32AtOffset: 8204 put: 1;
		uint32AtOffset: 8220 put: 3.
	self assert: (guest ioctl: 16r4008AE6A with: 8192) equals: 0.
	end := memory bytes size // 8 * 8.
	memory bytes uint32AtOffset: end - 8 put: 1.
	self assert: (guest ioctl: 16r4008AE6A with: end - 8) equals: -14.
	self assert: (guest ioctl: 16r4010AE67 with: 4096) equals: 0.
	self assert: (guest ioctl: 16r4010AE67 with: end) equals: -14
]

{ #category : 'tests' }
LPKvmTest >> testKickAGuestThatNeverStops [
	"jmp to itself. After the kick it can run again, and be kicked again."

	self needHost.
	self guestRunning: #[ 16rEB 16rFE ].
	2 timesRepeat: [
		[
		(Delay forMilliseconds: 50) wait.
		processor kick ] forkAt: Processor activePriority + 1.
		self assert: processor run equals: -4 ]
]

{ #category : 'tests' }
LPKvmTest >> testMemoryOutsideIsRefused [

	self needHost.
	guest := system createGuest: 0.
	self assert: (self setSlot: 0 at: 0 size: 4096 from: 65536) equals: -14.
	self assert: (self setSlot: 0 at: 0 size: 65536 from: 4096) equals: -14.
	self assert: (self setSlot: 0 at: 0 size: 4096 from: 0) equals: -14.
	self assert: (self setSlot: 0 at: 0 size: 4096 from: 16rFFFFFFFFFFFFF000) equals: -14.
	self assert: (self setSlot: 0 at: 0 size: 16rFFFFFFFFFFFFF000 from: 8192) equals: -14.
	self assert: (self setSlot: 0 at: 0 size: 4096 from: 8200) equals: -22.
	self assert: (guest ioctl: 16r4020AE46 with: memory bytes size - 16) equals: -14.
	"KVM_IRQFD and KVM_CREATE_DEVICE name descriptors of the host."
	self assert: (guest ioctl: 16r4020AE76 with: 4096) equals: -25.
	self assert: (guest ioctl: 16rC00CAEE0 with: 4096) equals: -25
]

{ #category : 'tests' }
LPKvmTest >> testMemoryThatMoves [
	"The guest goes on in another ByteArray, where the code says something else."

	| bytes |
	self needHost.
	self guestRunning: self helloCode.
	bytes := LPPinnedMemory bytes: 131072.
	bytes replaceFrom: 1 to: 65536 with: memory bytes startingAt: 1.
	bytes at: 8192 + 18 put: $C asInteger.
	memory setBytes: bytes.
	guest memoryMoved.
	self assert: self outputOfGuest equals: 'Cello from a guest' , String lf
]

{ #category : 'tests' }
LPKvmTest >> testTheImageGoesOnWhileAGuestRuns [
	"A process that wants to run every 10 ms, for a second in which a guest keeps its
	processor busy. To compare: the same while this process only waits."

	| alone busy |
	self needHost.
	self guestRunning: #[ 16rEB 16rFE ].
	alone := self ticksDuring: [ (Delay forMilliseconds: 1000) wait ].
	busy := self ticksDuring: [
		        [
		        (Delay forMilliseconds: 1000) wait.
		        processor kick ] forkAt: Processor activePriority + 2.
		        self assert: processor run equals: -4 ].
	{
		('without a guest' -> alone).
		('while the guest ran' -> busy) } do: [ :each |
		Stdio stdout
			<< each key << ', for a second: ' << each value first printString << ' ticks of 10 ms, the longest gap '
			<< each value second printString << ' us'; lf; flush ].
	"How often it can run depends on the machine, which others share."
	self assert: busy first > 20.
	self assert: busy second < 100000
]

{ #category : 'private' }
LPKvmTest >> ticksDuring: aBlock [
	"Answer how often a process that waits 10 ms each time ran, and its longest gap in
	microseconds."

	| ticks last longest ticking |
	ticks := 0.
	longest := 0.
	ticking := true.
	last := Time microsecondClockValue.
	[
	[ ticking ] whileTrue: [
		| now |
		(Delay forMilliseconds: 10) wait.
		now := Time microsecondClockValue.
		longest := longest max: now - last.
		last := now.
		ticks := ticks + 1 ] ] forkAt: Processor activePriority + 1.
	aBlock value.
	ticking := false.
	^ {
		  ticks.
		  longest }
]

{ #category : 'tests' }
LPKvmTest >> testTimeOfAnExit [
	"again: out dx, al; jmp again. How long it takes from one exit to the next, with the
	copies of struct kvm_run and the way through the thread."

	| count start |
	self needHost.
	self guestRunning: #[ 16rEE 16rEB 16rFD ].
	count := 2000.
	start := Time microsecondClockValue.
	count timesRepeat: [ self assert: processor run equals: 0 ].
	Stdio stdout
		<< 'one exit of the guest: ' << (Time microsecondClockValue - start / count) asFloat printString << ' us'; lf; flush.
	self assert: self exitReason equals: 2
]
