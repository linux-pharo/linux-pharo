"
I am the stream of bytes of a connection that a program in a guest has made (LPGuestSocket), as a server of Zinc wants it: I have what it sends to the stream of a socket, and as my own socket what LinuxPharo-Docker asks of one.
"
Class {
	#name : 'LPGuestStream',
	#superclass : 'Stream',
	#instVars : [
		'process',
		'unread',
		'position',
		'out'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'instance creation' }
LPGuestStream class >> on: aGuestProcess [

	^ self basicNew initialize setProcess: aGuestProcess
]

{ #category : 'testing' }
LPGuestStream >> atEnd [
	"Waits until there is something, or never will be."

	[ self isDataAvailable ] whileFalse: [
		self isConnected ifFalse: [ ^ true ].
		self waitForMore: 1000 ].
	^ false
]

{ #category : 'closing' }
LPGuestStream >> close [

	self flush.
	process closeInput
]

{ #category : 'socket' }
LPGuestStream >> dataAvailable [

	^ self isDataAvailable
]

{ #category : 'writing' }
LPGuestStream >> flush [

	| bytes |
	out position = 0 ifTrue: [ ^ self ].
	bytes := out contents.
	out reset.
	process
		type: bytes;
		waitForRoom
]

{ #category : 'initialization' }
LPGuestStream >> initialize [

	super initialize.
	unread := #[  ] readStream.
	position := 0.
	out := WriteStream on: (ByteArray new: 1024)
]

{ #category : 'testing' }
LPGuestStream >> isBinary [

	^ true
]

{ #category : 'testing' }
LPGuestStream >> isConnected [
	"Whether more may come. What was sent before can still be read."

	^ process console isClosed not
]

{ #category : 'testing' }
LPGuestStream >> isDataAvailable [

	| more |
	unread atEnd ifFalse: [ ^ true ].
	more := process console outputFrom: position.
	more value isEmpty ifTrue: [ ^ false ].
	position := more key.
	process console forgetUpTo: position.
	unread := more value asByteArray readStream.
	^ true
]

{ #category : 'socket' }
LPGuestStream >> isOtherEndClosed [

	^ self isConnected not
]

{ #category : 'reading' }
LPGuestStream >> next [

	^ self atEnd ifTrue: [ nil ] ifFalse: [ unread next ]
]

{ #category : 'reading' }
LPGuestStream >> next: aNumber [

	| bytes count |
	bytes := ByteArray new: aNumber.
	count := self readInto: bytes startingAt: 1 count: aNumber.
	^ count = aNumber ifTrue: [ bytes ] ifFalse: [ bytes first: count ]
]

{ #category : 'writing' }
LPGuestStream >> next: aNumber putAll: aCollection startingAt: anIndex [

	out next: aNumber putAll: aCollection asByteArray startingAt: anIndex
]

{ #category : 'writing' }
LPGuestStream >> nextPut: aByte [

	out nextPut: aByte
]

{ #category : 'writing' }
LPGuestStream >> nextPutAll: aCollection [

	out nextPutAll: aCollection asByteArray
]

{ #category : 'reading' }
LPGuestStream >> peek [

	^ self atEnd ifTrue: [ nil ] ifFalse: [ unread peek ]
]

{ #category : 'socket' }
LPGuestStream >> primSocket: aHandle sendData: bytes startIndex: start count: count [

	self flush.
	process
		type: (bytes copyFrom: start to: start + count - 1);
		waitForRoom.
	^ count
]

{ #category : 'reading' }
LPGuestStream >> readInto: aCollection startingAt: start count: count [

	| there |
	there := 0.
	[ there < count and: [ self atEnd not ] ] whileTrue: [
		there := there + (unread readInto: aCollection startingAt: start + there count: count - there) ].
	^ there
]

{ #category : 'socket' }
LPGuestStream >> receiveAvailableData [

	| bytes |
	bytes := self isDataAvailable ifTrue: [ unread upToEnd ] ifFalse: [ #[  ] ].
	^ bytes
]

{ #category : 'socket' }
LPGuestStream >> remoteAddress [
	"As of a client on this computer."

	^ #[ 127 0 0 1 ]
]

{ #category : 'initialization' }
LPGuestStream >> setProcess: aGuestProcess [

	process := aGuestProcess
]

{ #category : 'reading' }
LPGuestStream >> skip: aNumber [

	aNumber timesRepeat: [ self next ]
]

{ #category : 'socket' }
LPGuestStream >> socket [

	^ self
]

{ #category : 'socket' }
LPGuestStream >> socketError [
	"Not 0 when nobody reads any more."

	^ process hasEnded ifTrue: [ 32 ] ifFalse: [ 0 ]
]

{ #category : 'socket' }
LPGuestStream >> socketHandle [

	^ nil
]

{ #category : 'reading' }
LPGuestStream >> upToEnd [

	^ ByteArray streamContents: [ :all |
		  [ self atEnd ] whileFalse: [ all nextPutAll: unread upToEnd ] ]
]

{ #category : 'socket' }
LPGuestStream >> waitForDataFor: seconds ifClosed: closedBlock ifTimedOut: lateBlock [

	self isDataAvailable ifTrue: [ ^ self ].
	self isConnected ifFalse: [ ^ closedBlock value ].
	self waitForMore: seconds * 1000
]

{ #category : 'private' }
LPGuestStream >> waitForMore: milliseconds [

	process console waitPast: position milliseconds: milliseconds
]
