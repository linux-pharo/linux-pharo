"
I am the console of a guest: every byte its machine has written, in order, and a way to wait for more. Reading takes nothing away. A reader keeps the position up to which it has read, so several can follow the same guest.

	position := console position.
	guest type: 'uname -sm' , String lf.
	console waitFor: '# ' after: position timeoutSeconds: 10.
	console contentsFrom: position

The bytes are the ones the kernel wrote, one Character for each. Decoding them is the reader's business.
"
Class {
	#name : 'LPGuestConsole',
	#superclass : 'Object',
	#instVars : [
		'buffer',
		'position',
		'lock',
		'waiters',
		'closed'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'accessing' }
LPGuestConsole >> close [
	"No more is coming until the guest is started again. Who waits stops waiting."

	lock critical: [
		closed := true.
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
	closed := false
]

{ #category : 'writing' }
LPGuestConsole >> nextPutAll: aString [
	"What the machine writes."

	lock critical: [
		| end |
		end := position + aString size.
		end > buffer size ifTrue: [ buffer := (String new: end * 2) replaceFrom: 1 to: position with: buffer startingAt: 1; yourself ].
		buffer replaceFrom: position + 1 to: end with: aString startingAt: 1.
		position := end.
		self wake ]
]

{ #category : 'accessing' }
LPGuestConsole >> open [

	lock critical: [ closed := false ]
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
