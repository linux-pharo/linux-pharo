"
I am the console of a guest: every byte its machine has written, in order, and a way to wait for more. Reading takes nothing away. A reader keeps the position up to which it has read, so several can follow the same guest.

	position := console position.
	guest type: 'uname -sm' , String lf.
	console waitFor: '# ' after: position timeoutSeconds: 10.
	console contentsFrom: position

The bytes are the ones the kernel wrote, one Character for each. Decoding them is the reader's business.

A boot can begin with lines that are not a program's: openHidingUpTo: names the line that ends them. contents has every byte all the same, and outputFrom: leaves those lines out, also while they are still coming. A boot that ends without writing that line hides nothing, so that one can see why.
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
		'hidden',
		'marker',
		'bootStart'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'accessing' }
LPGuestConsole >> close [
	"No more is coming until the guest is started again. Who waits stops waiting."

	lock critical: [
		closed := true.
		marker := nil.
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
	hidden := OrderedCollection new.
	bootStart := 0
]

{ #category : 'accessing' }
LPGuestConsole >> isClosed [

	^ closed
]

{ #category : 'private' }
LPGuestConsole >> lookForMarkerFrom: anOldEnd upTo: aNewEnd [
	"Only from inside lock. When the line that ends the hidden part of this boot is there,
	note the part."

	| line start |
	line := marker , String lf.
	start := buffer findString: line startingAt: (bootStart max: anOldEnd - line size) + 1.
	(start = 0 or: [ start + line size - 1 > aNewEnd ]) ifTrue: [ ^ self ].
	hidden add: bootStart -> (start + line size - 1).
	marker := nil
]

{ #category : 'writing' }
LPGuestConsole >> nextPutAll: aString [
	"What the machine writes."

	lock critical: [
		| end |
		end := position + aString size.
		end > buffer size ifTrue: [ buffer := (String new: end * 2) replaceFrom: 1 to: position with: buffer startingAt: 1; yourself ].
		buffer replaceFrom: position + 1 to: end with: aString startingAt: 1.
		marker ifNotNil: [ self lookForMarkerFrom: position upTo: end ].
		position := end.
		self wake ]
]

{ #category : 'accessing' }
LPGuestConsole >> open [

	self openHidingUpTo: nil
]

{ #category : 'accessing' }
LPGuestConsole >> openHidingUpTo: aStringOrNil [
	"More is coming. With a line, what comes now up to and including that line is not
	output."

	lock critical: [
		closed := false.
		marker := aStringOrNil.
		bootStart := position ]
]

{ #category : 'accessing' }
LPGuestConsole >> outputEnd [
	"The position that a reader of output starts from who wants only what is still to come."

	^ marker ifNil: [ position ] ifNotNil: [ bootStart ]
]

{ #category : 'accessing' }
LPGuestConsole >> outputFrom: aPosition [
	"Answer the association of the position up to which I have read and what was output from
	aPosition to there. While a hidden part is still coming, the position is its start."

	^ lock critical: [
		  | end from out |
		  end := marker ifNil: [ position ] ifNotNil: [ bootStart ].
		  from := aPosition min: end.
		  out := WriteStream on: String new.
		  hidden do: [ :part |
			  (part value > from and: [ part key < end ]) ifTrue: [
				  part key > from ifTrue: [ out nextPutAll: (buffer copyFrom: from + 1 to: part key) ].
				  from := part value ] ].
		  from < end ifTrue: [ out nextPutAll: (buffer copyFrom: from + 1 to: end) ].
		  end -> out contents ]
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
