"
I am a ByteArray that does not move and whose first byte is at an address that is a multiple of the host's page size, which is what KVM asks of memory that it gives to a guest. I can stand where a guest's LPUserMemory stands when no Linux runs in the image.

The VM pins an object where it allocates it and has no say about the address, except that it takes the bytes for one object after the other from a large free chunk. So I allocate one, compute how much longer another has to be for the next after it to begin right, and go on until one does (bytes:).

	LPPinnedMemory new: 16r10000
"
Class {
	#name : 'LPPinnedMemory',
	#superclass : 'Object',
	#instVars : [
		'bytes'
	],
	#category : 'LinuxPharo-Kvm',
	#package : 'LinuxPharo-Kvm'
}

{ #category : 'allocating' }
LPPinnedMemory class >> bytes: aSize [
	"Answer a pinned ByteArray of at least aSize bytes of zeros that begins at a multiple of
	the page size. The ones that did not are garbage afterwards: about three times aSize,
	sixteen times at the very worst."

	| found |
	aSize * 4 <= (Smalltalk vm parameterAt: 54) ifTrue: [ found := self tryBytes: aSize ].
	found ifNotNil: [ ^ found ].
	"One new piece of memory that several fit into"
	Smalltalk growMemoryByAtLeast: aSize * 4 + (self pageSize * 4).
	found := self tryBytes: aSize.
	found ifNotNil: [ ^ found ].
	^ self error: 'No memory at the beginning of a page'
]

{ #category : 'testing' }
LPPinnedMemory class >> isAligned: aByteArray [

	^ (LPHostThread addressOf: aByteArray) \\ self pageSize = 0
]

{ #category : 'instance creation' }
LPPinnedMemory class >> new: aSize [

	^ self new setBytes: (self bytes: aSize)
]

{ #category : 'private' }
LPPinnedMemory class >> nextAfter: aByteArray [
	"The address of the first byte of a large object that the VM puts right after
	aByteArray: its header takes 16 bytes."

	^ (LPHostThread addressOf: aByteArray) + (aByteArray size + 7 // 8 * 8) + 16
]

{ #category : 'accessing' }
LPPinnedMemory class >> pageSize [

	^ 4096
]

{ #category : 'private' }
LPPinnedMemory class >> tryBytes: aSize [
	"Answer nil when eight allocations did not do it. The VM may take the objects from two
	free chunks in turn, so what the next one will lie after is not always the last one:
	it is the one that lies as far back in the order of allocation as it did last time."

	| made back bytes longer after |
	made := OrderedCollection new.
	back := 1.
	longer := 0.
	[
	8 timesRepeat: [
		bytes := ByteArray newPinned: aSize + longer.
		(self isAligned: bytes) ifTrue: [ ^ bytes ].
		after := made findLast: [ :each | (self nextAfter: each) = (LPHostThread addressOf: bytes) ].
		made add: bytes.
		after > 0 ifTrue: [ back := made size - after ].
		"Long enough that what comes to lie after it is right"
		after := made at: (made size + 1 - back max: 1).
		longer := ((self nextAfter: after) + aSize + 16) negated \\ self pageSize ].
	^ nil ] ensure: [ made do: [ :each | each setPinnedInMemory: false ] ]
]

{ #category : 'accessing' }
LPPinnedMemory >> bytes [

	^ bytes
]

{ #category : 'initialization' }
LPPinnedMemory >> setBytes: aByteArray [

	bytes := aByteArray
]
