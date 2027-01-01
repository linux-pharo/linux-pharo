"
I stand in the place of a machine's linear memory, pass every access on to it, and note who writes into one range. LPKernelProbe>>watchFrom:to: makes me; remove takes me out again.

The translated code sends its loads and stores to the memory as messages. That is why neither the kernel nor the VM has to know about me. Every access becomes two sends, so the kernel is slower while I am there.
"
Class {
	#name : 'LPWatchedMemory',
	#superclass : 'Object',
	#instVars : [
		'machine',
		'bytes',
		'low',
		'high',
		'writes'
	],
	#category : 'LinuxPharo-Debugging',
	#package : 'LinuxPharo-Debugging'
}

{ #category : 'instance creation' }
LPWatchedMemory class >> on: aMachine from: anAddress to: anEndAddress [

	^ self new setMachine: aMachine from: anAddress to: anEndAddress
]

{ #category : 'accessing' }
LPWatchedMemory >> bytes [
	"The memory I stand in front of, for a primitive that copies out of it and takes nothing
	but a ByteArray (ByteArray>>copyBytesFrom:to:with:startingAt:)."

	^ bytes
]

{ #category : 'reflective operations' }
LPWatchedMemory >> doesNotUnderstand: aMessage [
	"Loads, and whatever else the memory answers. The stores are in noteWrite:"

	| selector first |
	selector := aMessage selector.
	(selector endsWith: 'put:') ifTrue: [
		first := aMessage arguments first.
		(selector beginsWith: 'from:')
			ifTrue: [ self noteWriteFrom: first - 1 to: (aMessage arguments at: 2) ]
			ifFalse: [
				(selector beginsWith: 'at:') ifTrue: [ first := first - 1 ].
				"No store is wider than 8 bytes: take the width out of the name."
				self noteWriteFrom: first to: first + (self widthOf: selector) ] ].
	(selector numArgs = 4 and: [ (selector includesSubstring: 'rom:to:with:startingAt:') ]) ifTrue: [
		self noteWriteFrom: aMessage arguments first - 1 to: (aMessage arguments at: 2).
		(aMessage arguments at: 3) == self ifTrue: [ aMessage arguments at: 3 put: bytes ] ].
	^ aMessage sendTo: bytes
]

{ #category : 'private' }
LPWatchedMemory >> noteWriteFrom: start to: end [

	(start < high and: [ end > low ]) ifFalse: [ ^ self ].
	writes add: start -> (machine cStackFrom: thisContext) asArray
]

{ #category : 'watching' }
LPWatchedMemory >> remove [
	"The machine has its memory back. What I noted stays."

	machine memory == self ifTrue: [ machine instVarNamed: 'memory' put: bytes ]
]

{ #category : 'initialization' }
LPWatchedMemory >> setMachine: aMachine from: anAddress to: anEndAddress [

	machine := aMachine.
	bytes := aMachine memory.
	low := anAddress.
	high := anEndAddress.
	writes := OrderedCollection new.
	machine instVarNamed: 'memory' put: self
]

{ #category : 'accessing' }
LPWatchedMemory >> size [

	^ bytes size
]

{ #category : 'private' }
LPWatchedMemory >> widthOf: selector [
	"uint32AtOffset:put: writes 4 bytes, at:put: one."

	| digits |
	digits := selector select: [ :each | each isDigit ].
	^ digits ifEmpty: [ 1 ] ifNotEmpty: [ digits asInteger // 8 ]
]

{ #category : 'accessing' }
LPWatchedMemory >> writes [
	"Address -> the C functions that were open, innermost first; in the order of the writes."

	^ writes
]
