"
I am the console of a guest, or of a program in it: every byte written, in order, and a way to wait for more. Reading takes nothing away. A reader keeps the position up to which it has read, so several can follow the same guest.

	position := console position.
	guest type: 'uname -sm' , String lf.
	console waitFor: '# ' after: position timeoutSeconds: 10.
	console contentsFrom: position

The bytes are the ones the kernel wrote, one Character for each. Decoding them is the reader's business.

I know of each byte whether it is a program's #output (its standard output or its terminal), its #error, or what the #kernel wrote around it. contents has every byte. outputFrom: leaves out the kernel's, and piecesFrom: answers the two kinds apart. With openForProgram nothing is output until programStarted; a boot that closes before that shows what the kernel wrote, so that one can see why.
"
Class {
	#name : 'LPGuestConsole',
	#superclass : 'Object',
	#instVars : [
		'buffer',
		'position',
		'lock',
		'waiters',
		'closed',
		'kinds',
		'held'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'accessing' }
LPGuestConsole >> close [
	"No more is coming until the guest is started again. Who waits stops waiting."

	lock critical: [
		closed := true.
		held ifNotNil: [ self showFrom: held ].
		held := nil.
		self wake ]
]

{ #category : 'accessing' }
LPGuestConsole >> contents [

	^ self contentsFrom: 0
]

{ #category : 'accessing' }
LPGuestConsole >> contentsFrom: aPosition [
	"What was written after the first aPosition bytes."

	^ lock critical: [ buffer copyFrom: aPosition + 1 to: position ]
]

{ #category : 'private' }
LPGuestConsole >> endOf: aString after: aPosition upTo: anEnd [
	"The position just behind the first aString after aPosition, or nil when there is none
	within the first anEnd bytes."

	| start |
	start := buffer findString: aString startingAt: aPosition + 1.
	(start = 0 or: [ start + aString size - 1 > anEnd ]) ifTrue: [ ^ nil ].
	^ start + aString size - 1
]

{ #category : 'writing' }
LPGuestConsole >> flush [
	"The machine sends this after it has written. What was written is there already."
]

{ #category : 'initialization' }
LPGuestConsole >> initialize [

	super initialize.
	buffer := String new: 4096.
	position := 0.
	lock := Semaphore forMutualExclusion.
	waiters := OrderedCollection new.
	closed := false.
	kinds := OrderedCollection new
]

{ #category : 'accessing' }
LPGuestConsole >> isClosed [

	^ closed
]

{ #category : 'accessing' }
LPGuestConsole >> position [
	"How many bytes have been written."

	^ position
]

{ #category : 'waiting' }
LPGuestConsole >> waitFor: aString after: aPosition timeoutSeconds: aNumber [
	"Wait until aString has been written after aPosition. Answer what was written from
	aPosition up to and including it, or nil when the time has passed or the guest has
	ended without writing it."

	| deadline |
	deadline := Time millisecondClockValue + (aNumber * 1000) asInteger.
	[
	| ended seen end left |
	ended := closed.
	seen := position.
	end := lock critical: [ self endOf: aString after: aPosition upTo: seen ].
	end ifNotNil: [ ^ lock critical: [ buffer copyFrom: aPosition + 1 to: end ] ].
	left := deadline - Time millisecondClockValue.
	(ended or: [ left <= 0 ]) ifTrue: [ ^ nil ].
	self waitPast: seen milliseconds: left ] repeat
]

{ #category : 'waiting' }
LPGuestConsole >> waitPast: aPosition milliseconds: aNumber [
	"Return when more than aPosition bytes have been written, when the guest has ended, or
	after aNumber milliseconds."

	| signal |
	signal := lock critical: [
		          (position > aPosition or: [ closed ])
			          ifTrue: [ nil ]
			          ifFalse: [ waiters add: Semaphore new ] ].
	signal ifNil: [ ^ self ].
	signal waitTimeoutMilliseconds: aNumber.
	lock critical: [ waiters remove: signal ifAbsent: [  ] ]
]

{ #category : 'private' }
LPGuestConsole >> wake [
	"Only from inside lock."

	waiters do: [ :each | each signal ].
	waiters removeAll
]

{ #category : 'private' }
LPGuestConsole >> indexOfKindAt: aPosition [
	"Of the association in kinds that the byte after aPosition belongs to. Who asks reads near
	the end."

	| index |
	index := kinds size.
	[ index > 1 and: [ (kinds at: index - 1) key > aPosition ] ] whileTrue: [ index := index - 1 ].
	^ index
]

{ #category : 'writing' }
LPGuestConsole >> nextPutAll: aString [
	"What the machine writes, when all of it is output."

	self nextPutAll: aString from: #output
]

{ #category : 'writing' }
LPGuestConsole >> nextPutAll: aString from: aSymbol [
	"aSymbol says what wrote it: #output, #error or #kernel."

	aString isEmpty ifTrue: [ ^ self ].
	lock critical: [
		| end |
		end := position + aString size.
		end > buffer size ifTrue: [ buffer := (String new: end * 2) replaceFrom: 1 to: position with: buffer startingAt: 1; yourself ].
		buffer replaceFrom: position + 1 to: end with: aString startingAt: 1.
		position := end.
		(kinds isNotEmpty and: [ kinds last value == aSymbol ])
			ifTrue: [ kinds last key: end ]
			ifFalse: [ kinds add: end -> aSymbol ].
		self wake ]
]

{ #category : 'accessing' }
LPGuestConsole >> open [
	"More is coming."

	lock critical: [ closed := false ]
]

{ #category : 'accessing' }
LPGuestConsole >> openForProgram [
	"More is coming, and until programStarted it is not output."

	lock critical: [
		closed := false.
		held := position ]
]

{ #category : 'accessing' }
LPGuestConsole >> outputEnd [
	"The position that a reader of output starts from who wants only what is still to come."

	^ held ifNil: [ position ]
]

{ #category : 'accessing' }
LPGuestConsole >> outputFrom: aPosition [
	"Answer the association of the position up to which I have read and what was output from
	aPosition to there."

	| pieces |
	pieces := self piecesFrom: aPosition.
	^ pieces key -> (String streamContents: [ :stream | pieces value do: [ :each | stream nextPutAll: each value ] ])
]

{ #category : 'accessing' }
LPGuestConsole >> piecesFrom: aPosition [
	"Answer the association of the position up to which I have read and the output from
	aPosition to there: an array of associations of #output or #error and a String."

	^ lock critical: [
		  | end from pieces index |
		  end := self outputEnd.
		  from := aPosition min: end.
		  pieces := OrderedCollection new.
		  from < end ifTrue: [
			  index := self indexOfKindAt: from.
			  [ from < end ] whileTrue: [
				  | part to |
				  part := kinds at: index.
				  to := part key min: end.
				  part value == #kernel ifFalse: [ pieces add: part value -> (buffer copyFrom: from + 1 to: to) ].
				  from := to.
				  index := index + 1 ] ].
		  end -> pieces asArray ]
]

{ #category : 'accessing' }
LPGuestConsole >> programStarted [

	lock critical: [
		held := nil.
		self wake ]
]

{ #category : 'private' }
LPGuestConsole >> showFrom: aPosition [
	"Only from inside lock. What the kernel has written since is output after all."

	| index |
	aPosition = position ifTrue: [ ^ self ].
	index := self indexOfKindAt: aPosition.
	(index = 1 ifTrue: [ 0 ] ifFalse: [ (kinds at: index - 1) key ]) < aPosition ifTrue: [
		kinds add: aPosition -> (kinds at: index) value beforeIndex: index.
		index := index + 1 ].
	index to: kinds size do: [ :each | (kinds at: each) value: #output ]
]
