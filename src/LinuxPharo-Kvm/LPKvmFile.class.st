"
I am what one file descriptor of KVM stands for: /dev/kvm itself (LPKvmSystem), a virtual machine (LPKvmGuest) or one of its processors (LPKvmProcessor). A program inside the image knows me by a number, never by the host's descriptor, which I keep.

A request of ioctl goes to the host only when my class lists it (numberRequests, structureRequests) or has a method for it (ownRequests); every other one is ENOTTY. That keeps out what names a file descriptor or an address of the host in a way that nobody here would translate or check.

A structure is never passed to the host where the program has it. I copy it to a buffer of my own and, when the request answers something, back. The range is checked against the program's memory once, for the size that the copy then has: a processor of the guest may be writing to the same memory at that moment, and a count in it that grew after the check would make the host write past the end.

- thread: the LPHostThread that makes my calls.
- descriptor: the host's.
- memory: what answers the bytes of the program I belong to (an LPUserMemory or an LPPinnedMemory).
- owner: who made me.
"
Class {
	#name : 'LPKvmFile',
	#superclass : 'Object',
	#instVars : [
		'thread',
		'descriptor',
		'memory',
		'owner'
	],
	#category : 'LinuxPharo-Kvm',
	#package : 'LinuxPharo-Kvm'
}

{ #category : 'requests' }
LPKvmFile class >> numberRequests [
	"The requests whose argument is a number that the host may see as it is."

	^ #(  )
]

{ #category : 'requests' }
LPKvmFile class >> ownRequests [
	"Requests and the selectors of my methods for them, which take the argument."

	^ #(  )
]

{ #category : 'requests' }
LPKvmFile class >> structureRequests [
	"The requests whose argument is the address of a structure of the size that the request
	itself says; or, in an Array, a request whose structure ends in as many entries as its
	first word says, with the size without them and the size of one."

	^ #(  )
]

{ #category : 'closing' }
LPKvmFile >> close [

	descriptor ifNil: [ ^ self ].
	self isAlive ifTrue: [ thread close: descriptor ].
	descriptor := nil
]

{ #category : 'errors' }
LPKvmFile >> badAddress [
	"EFAULT"

	^ -14
]

{ #category : 'errors' }
LPKvmFile >> badArgument [
	"EINVAL"

	^ -22
]

{ #category : 'errors' }
LPKvmFile >> badOwner [
	"EIO: what KVM answers to a process that did not make the machine, for instance a child
	of fork, and what I answer when the host's file is gone."

	^ -5
]

{ #category : 'errors' }
LPKvmFile >> badRequest [
	"ENOTTY"

	^ -25
]

{ #category : 'errors' }
LPKvmFile >> tooLarge [
	"E2BIG"

	^ -7
]

{ #category : 'private' }
LPKvmFile >> copyIn: aSize from: anAddress [
	"Answer a pinned copy of a range of the program's memory, or nil when it is not inside."

	| copy |
	(self holds: anAddress size: aSize) ifFalse: [ ^ nil ].
	copy := ByteArray newPinned: aSize.
	copy replaceFrom: 1 to: aSize with: memory bytes startingAt: anAddress + 1.
	^ copy
]

{ #category : 'accessing' }
LPKvmFile >> descriptor [

	^ descriptor
]

{ #category : 'testing' }
LPKvmFile >> holds: anAddress size: aSize [
	"Whether the range lies in the program's memory. Its first page is never given out."

	^ anAddress >= 4096 and: [ anAddress + aSize <= memory bytes size ]
]

{ #category : 'requests' }
LPKvmFile >> ioctl: aRequest with: aNumber [
	"Answer the result or a negative error number, like the system call."

	self isAlive ifFalse: [ ^ self badOwner ].
	self class ownRequests pairsDo: [ :request :selector |
		request = aRequest ifTrue: [ ^ self perform: selector with: aNumber ] ].
	(self class numberRequests includes: aRequest) ifTrue: [ ^ self request: aRequest with: aNumber ].
	self class structureRequests do: [ :each |
		each = aRequest ifTrue: [ ^ self structure: aRequest size: (self sizeOf: aRequest) at: aNumber ].
		(each isArray and: [ each first = aRequest ]) ifTrue: [
			^ self structure: aRequest header: each second entry: each third at: aNumber ] ].
	^ self badRequest
]

{ #category : 'testing' }
LPKvmFile >> isAlive [

	^ descriptor notNil and: [ thread isOfThisSession ]
]

{ #category : 'accessing' }
LPKvmFile >> memory [

	^ memory
]

{ #category : 'private' }
LPKvmFile >> request: aRequest with: aNumber [

	^ thread ioctl: descriptor request: aRequest with: aNumber
]

{ #category : 'private' }
LPKvmFile >> request: aRequest withBytes: aPinnedByteArray [

	^ self request: aRequest with: (LPHostThread addressOf: aPinnedByteArray)
]

{ #category : 'initialization' }
LPKvmFile >> setDescriptor: anInteger thread: aThread memory: aMemory owner: anObject [

	descriptor := anInteger.
	thread := aThread.
	memory := aMemory.
	owner := anObject
]

{ #category : 'private' }
LPKvmFile >> sizeOf: aRequest [
	"The size of the structure, which the number of the request holds."

	^ (aRequest bitShift: -16) bitAnd: 16r3FFF
]

{ #category : 'private' }
LPKvmFile >> structure: aRequest header: aSize entry: anotherSize at: anAddress [

	| count |
	(self holds: anAddress size: 4) ifFalse: [ ^ self badAddress ].
	count := memory bytes uint32AtOffset: anAddress.
	count > 1024 ifTrue: [ ^ self tooLarge ].
	^ self structure: aRequest size: aSize + (count * anotherSize) at: anAddress count: count
]

{ #category : 'private' }
LPKvmFile >> structure: aRequest size: aSize at: anAddress [

	^ self structure: aRequest size: aSize at: anAddress count: nil
]

{ #category : 'private' }
LPKvmFile >> structure: aRequest size: aSize at: anAddress count: aNumberOrNil [
	"aNumberOrNil is the count that aSize was computed from: what the copy says, whatever
	the program's memory has become. The host writes a count even when it answers that the
	room was too small, so the structure is copied back then as well."

	| copy result |
	copy := self copyIn: aSize from: anAddress.
	copy ifNil: [ ^ self badAddress ].
	aNumberOrNil ifNotNil: [ copy uint32AtOffset: 0 put: aNumberOrNil ].
	result := self request: aRequest withBytes: copy.
	((aRequest bitShift: -31) = 1 and: [ result >= 0 or: [ result = self tooLarge ] ]) ifTrue: [
		memory bytes replaceFrom: anAddress + 1 to: anAddress + aSize with: copy startingAt: 1 ].
	^ result
]
