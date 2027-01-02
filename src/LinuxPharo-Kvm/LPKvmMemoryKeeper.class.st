"
I keep the memory of a process (LPUserMemory) fit for guests, from the moment the process opens /dev/kvm: its ByteArray is pinned and begins with a page of the host. When the memory needs a larger one, I make it, and tell the guests. While one of their processors runs the bytes cannot move; then the program gets no memory that would need it. So that it seldom does, every ByteArray I make has room to spare.
"
Class {
	#name : 'LPKvmMemoryKeeper',
	#superclass : 'Object',
	#instVars : [
		'guests',
		'releasedBlock'
	],
	#category : 'LinuxPharo-Kvm',
	#package : 'LinuxPharo-Kvm'
}

{ #category : 'guests' }
LPKvmMemoryKeeper >> add: aGuest [

	guests add: aGuest
]

{ #category : 'memory' }
LPKvmMemoryKeeper >> canMove [

	^ guests noneSatisfy: [ :each | each isRunning ]
]

{ #category : 'guests' }
LPKvmMemoryKeeper >> forget: aFile [

	guests remove: aFile ifAbsent: [  ]
]

{ #category : 'initialization' }
LPKvmMemoryKeeper >> initialize [

	super initialize.
	guests := OrderedCollection new.
	releasedBlock := [  ]
]

{ #category : 'memory' }
LPKvmMemoryKeeper >> moved [
	"The memory has the ByteArray that zeros: answered last."

	guests do: [ :each | each memoryMoved ]
]

{ #category : 'memory' }
LPKvmMemoryKeeper >> released [
	"The process has ended, and its ByteArray will serve another."

	guests do: [ :each | each memoryReleased ].
	guests removeAll.
	releasedBlock value
]

{ #category : 'memory' }
LPKvmMemoryKeeper >> room [
	"How many bytes more than the program needs now a new ByteArray gets: for the stacks of
	threads and what they allocate while a guest runs."

	^ 32 * 1024 * 1024
]

{ #category : 'initialization' }
LPKvmMemoryKeeper >> whenReleased: aBlock [

	releasedBlock := aBlock
]

{ #category : 'memory' }
LPKvmMemoryKeeper >> zeros: aSize [
	"A ByteArray for the memory, of at least aSize bytes."

	^ LPPinnedMemory bytes: aSize
]
