"
I am the memory of one process of the Linux that runs in this image: a ByteArray of its own, apart from the kernel's linear memory and from every other process's. An address of a program is an offset into its process's memory, so every process sees its variables and its stack at the same addresses, and no program can read or write another's memory or the kernel's.

The kernel makes me when it loads a program (pharo_host_user_create), copies me for the child of a fork (pharo_host_user_copy, which is my copy), and asks me for memory when the program maps some (pharo_host_user_map). It reads and writes my bytes only through the kernel machine's calls for user memory (LPKernelMachine, protocol user memory).

- bytes: the memory. It can be larger than what is in use: when it has to grow, a new ByteArray half as large again takes its place, so that a program that maps memory many times is not copied every time.
- top: the address after the last byte in use. Everything from there on is zeros.
- free: the ranges below top that were unmapped, each as first address -> length, in the order of their addresses. They hold zeros.
- programs: the instances of LPUserProgram that run in me, the threads of the process. They hold the ByteArray itself, so they are told when another takes its place.
- spares: ByteArrays of processes that have ended, which the memories of one kernel share (the kernel machine owns the collection). Each is kept as the ByteArray -> how far it may hold something other than zeros. A process that starts, a child of fork and a memory that grows take one of these when one has a fitting size, and allocate only when none has. Allocating is what costs: a large ByteArray is new memory from the host every time, and the ones left behind are freed only by a full garbage collection (measured in experiments/fork-copy: a fork of 1 MiB takes 4 ms with a new ByteArray and 0.5 ms with a reused one).
- keeper: nil, or what decides where my ByteArray may be, for a process whose bytes somebody outside of the image uses too (LPKvmMemoryKeeper). It makes the ByteArray (zeros:), hears that it is in use (moved) and that it is no longer mine (released), and says whether it may be replaced now (canMove) and how much room a new one gets (room).

	memory := LPUserMemory new: 16r20000.
	address := memory map: 16r10000.
	memory unmap: address length: 16r10000
"
Class {
	#name : 'LPUserMemory',
	#superclass : 'Object',
	#instVars : [
		'bytes',
		'top',
		'free',
		'programs',
		'spares',
		'keeper'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'instance creation' }
LPUserMemory class >> new: aSize [

	^ self new: aSize spares: OrderedCollection new
]

{ #category : 'instance creation' }
LPUserMemory class >> new: aSize spares: aCollection [
	"A memory of aSize bytes of zeros. aCollection is where the memories of one kernel
	leave their ByteArrays when they end and look for one when they need one."

	^ self basicNew setSize: aSize spares: aCollection
]

{ #category : 'accessing' }
LPUserMemory >> add: aProgram [
	"aProgram runs in me from now on."

	programs add: aProgram
]

{ #category : 'accessing' }
LPUserMemory >> bytes [

	^ bytes
]

{ #category : 'mapping' }
LPUserMemory >> canMap: aLength [
	"Whether map: can be sent. It cannot when my ByteArray would have to be replaced and has
	to stay where it is."

	^ keeper isNil or: [ keeper canMove or: [ (self growthFor: aLength) = 0 ] ]
]

{ #category : 'mapping' }
LPUserMemory >> growthFor: aLength [
	"How many bytes my ByteArray would grow by if aLength more were mapped now; 0 when a
	free range or the room above top takes them."

	(free anySatisfy: [ :each | each value >= aLength ]) ifTrue: [ ^ 0 ].
	top + aLength <= bytes size ifTrue: [ ^ 0 ].
	^ (self sizeFor: top + aLength) - bytes size
]

{ #category : 'accessing' }
LPUserMemory >> keeper [

	^ keeper
]

{ #category : 'accessing' }
LPUserMemory >> keeper: aKeeper [
	"My contents move to a ByteArray that aKeeper makes, now and whenever I grow."

	keeper := aKeeper.
	self replaceBytes: (self sizeFor: top)
]

{ #category : 'mapping' }
LPUserMemory >> map: aLength [
	"Answer the address of aLength bytes of zeros that nothing uses: the first free range
	that is large enough, or else the bytes at top, for which my ByteArray grows when it
	has to. aLength is a multiple of the page size."

	| address |
	free doWithIndex: [ :each :index |
		each value >= aLength ifTrue: [
			address := each key.
			each value = aLength
				ifTrue: [ free removeAt: index ]
				ifFalse: [ free at: index put: address + aLength -> (each value - aLength) ].
			^ address ] ].
	address := top.
	top + aLength > bytes size ifTrue: [ self replaceBytes: (self sizeFor: top + aLength) ].
	top := top + aLength.
	^ address
]

{ #category : 'copying' }
LPUserMemory >> postCopy [
	"The memory of a child of fork: the same contents in a ByteArray of its own, a spare
	one or a new one. No program runs in it yet. Nothing above top is copied: there are
	only zeros. Not bytes copy: when the VM has no free chunk of that size, its primitive
	fails instead of asking for more memory, and the method then copies one byte at a time
	in Smalltalk."

	| original |
	original := bytes.
	bytes := self zerosOfAtLeast: original size keeping: top.
	bytes replaceFrom: 1 to: top with: original startingAt: 1.
	free := free collect: [ :each | each copy ].
	keeper := nil.
	programs := OrderedCollection new
]

{ #category : 'initialization' }
LPUserMemory >> release [
	"The process has ended. My ByteArray is a spare one from now on; I must not be used
	again. At most eight are kept, the newest ones."

	bytes isEmpty ifTrue: [ ^ self ].
	keeper ifNotNil: [
		keeper released.
		keeper := nil.
		bytes setPinnedInMemory: false ].
	spares addLast: bytes -> top.
	spares size > 8 ifTrue: [ spares removeFirst ].
	bytes := #[  ].
	top := 0
]

{ #category : 'private' }
LPUserMemory >> replaceBytes: aSize [
	"A ByteArray of at least aSize bytes takes the place of mine, with its contents, and
	mine becomes a spare one. Nothing above top is copied: there are only zeros."

	| grown old |
	old := bytes.
	grown := keeper
		         ifNil: [ self zerosOfAtLeast: aSize keeping: top ]
		         ifNotNil: [ keeper zeros: aSize ].
	grown replaceFrom: 1 to: top with: old startingAt: 1.
	bytes := grown.
	programs do: [ :each | each memory: grown ].
	keeper ifNotNil: [
		keeper moved.
		old setPinnedInMemory: false ].
	spares addLast: old -> top.
	spares size > 8 ifTrue: [ spares removeFirst ]
]

{ #category : 'accessing' }
LPUserMemory >> remove: aProgram [
	"aProgram, a thread, is over."

	programs remove: aProgram ifAbsent: [  ]
]

{ #category : 'initialization' }
LPUserMemory >> setSize: aSize spares: aCollection [

	spares := aCollection.
	bytes := self zerosOfAtLeast: aSize keeping: 0.
	top := aSize.
	free := OrderedCollection new.
	programs := OrderedCollection new
]

{ #category : 'accessing' }
LPUserMemory >> size [
	"The bytes I hold, in use or not."

	^ bytes size
]

{ #category : 'private' }
LPUserMemory >> sizeFor: aSize [
	"The size to grow to when aSize bytes are needed: half as large again as now, or what
	is needed if that is more, in whole pages. With a keeper, what is needed and the room
	it wants: a guest's memory may be most of it, and half of that again would be a lot."

	| wanted |
	wanted := keeper
		          ifNil: [ aSize max: bytes size * 3 // 2 ]
		          ifNotNil: [ aSize + keeper room ].
	^ wanted + 4095 // 4096 * 4096
]

{ #category : 'accessing' }
LPUserMemory >> top [

	^ top
]

{ #category : 'private' }
LPUserMemory >> zerosOfAtLeast: aSize keeping: aNumberOfBytes [
	"A ByteArray of aSize bytes or up to twice as many, in which everything after the first
	aNumberOfBytes is zeros; the caller writes those first bytes itself. A spare one when
	one fits, the smallest of them; its bytes that may hold something are cleared from
	aNumberOfBytes on. Else a new one."

	| found taken |
	spares do: [ :each |
		(each key size between: aSize and: aSize * 2) ifTrue: [
			(found isNil or: [ each key size < found key size ]) ifTrue: [ found := each ] ] ].
	found ifNil: [ ^ ByteArray new: aSize ].
	spares remove: found.
	taken := found key.
	found value > aNumberOfBytes ifTrue: [ taken from: aNumberOfBytes + 1 to: found value put: 0 ].
	^ taken
]

{ #category : 'mapping' }
LPUserMemory >> unmap: anAddress length: aLength [
	"Give back aLength bytes at anAddress, which map: answered, whole or as parts of what
	it answered. Answer whether the range could be taken: it has to lie in what is in use
	and must not touch a range that is free already. The bytes become zeros; a range that
	ends at top lowers top instead of being kept."

	| end index |
	end := anAddress + aLength.
	(aLength > 0 and: [ end <= top ]) ifFalse: [ ^ false ].
	index := 1.
	[ index <= free size and: [ (free at: index) key < anAddress ] ] whileTrue: [ index := index + 1 ].
	(index > 1 and: [ (free at: index - 1) key + (free at: index - 1) value > anAddress ]) ifTrue: [ ^ false ].
	(index <= free size and: [ (free at: index) key < end ]) ifTrue: [ ^ false ].
	bytes from: anAddress + 1 to: end put: 0.
	free add: anAddress -> aLength beforeIndex: index.
	(index < free size and: [ (free at: index + 1) key = end ]) ifTrue: [
		(free at: index) value: aLength + (free at: index + 1) value.
		free removeAt: index + 1 ].
	(index > 1 and: [ (free at: index - 1) key + (free at: index - 1) value = anAddress ]) ifTrue: [
		(free at: index - 1) value: (free at: index - 1) value + (free at: index) value.
		free removeAt: index.
		index := index - 1 ].
	(free at: index) key + (free at: index) value = top ifTrue: [
		top := (free at: index) key.
		free removeAt: index ].
	^ true
]
