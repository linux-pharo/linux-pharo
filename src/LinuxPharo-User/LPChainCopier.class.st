"
I copy a chain of contexts so that the copy can run beside the original: the call stack of a child made by fork.

	copier := LPChainCopier new.
	copier replace: parentProgram with: childProgram.
	top := copier copyFrom: topContext through: bottomContext.
	bottom := copier mapped: bottomContext

The copy of the bottom context has no sender; whoever runs the chain gives it one.

A context is copied with its slots, and the slots are then pointed at the copy's side:

- the sender, to the copy of the sender;
- the receiver and any slot that holds the replaced object, to its replacement (a context of a translated function has the program's instance as receiver);
- in the mode #full, three more kinds of object that a slot holds directly. An Array is copied: a translated function with more values alive than a method has temporaries keeps the rest in one (a temp vector), and so does Smalltalk code whose blocks write to an outer temporary. A block whose home context is in the chain is copied and given the copied home, so that a return from the block leaves the copied method. An exception is copied and its contexts mapped, so that its handler returns to the copied chain.

The mode #chain does the first two only. It is what Context>>copyTo: does, plus the receiver. It is enough when every context of the chain belongs to a translated function with no temp vector or to a method without blocks.

- map: original to copy, by identity.
- mode: #full or #chain.
"
Class {
	#name : 'LPChainCopier',
	#superclass : 'Object',
	#instVars : [
		'map',
		'mode'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'copying' }
LPChainCopier >> copyFrom: top through: bottom [
	"Answer the copy of top. The chain is copied first and fixed afterwards, because a slot
	may refer to a context further down."

	| originals context |
	originals := OrderedCollection new.
	context := top.
	[
	originals add: context.
	context == bottom ] whileFalse: [
		context := context sender.
		context ifNil: [ ^ self error: 'the bottom context is not below the top one' ] ].
	originals do: [ :each | map at: each put: each copy ].
	originals do: [ :each | self fix: (map at: each) ].
	^ map at: top
]

{ #category : 'accessing' }
LPChainCopier >> copiedContexts [

	^ map keys count: [ :each | each class == Context ]
]

{ #category : 'accessing' }
LPChainCopier >> copiedMethods [
	"The methods and blocks whose contexts were copied."

	^ ((map keys select: [ :each | each class == Context ]) collect: [ :each | each compiledCode ]) asIdentitySet
]

{ #category : 'private' }
LPChainCopier >> copyOfArray: anArray [

	| copy |
	copy := anArray copy.
	map at: anArray put: copy.
	1 to: copy size do: [ :index | copy at: index put: (self mapped: (copy at: index)) ].
	^ copy
]

{ #category : 'private' }
LPChainCopier >> copyOfBlock: aBlock [
	"The values a block copied when it was made are its indexed slots; a temp vector it
	shares with its home is one of them."

	| copy |
	copy := aBlock copy.
	map at: aBlock put: copy.
	copy outerContext: (map at: aBlock outerContext).
	copy receiver: (self mapped: aBlock receiver).
	1 to: copy basicSize do: [ :index | copy basicAt: index put: (self mapped: (copy basicAt: index)) ].
	^ copy
]

{ #category : 'private' }
LPChainCopier >> copyOfException: anException [

	| copy |
	copy := anException copy.
	map at: anException put: copy.
	1 to: copy class instSize do: [ :index |
		| value |
		value := copy instVarAt: index.
		value class == Context ifTrue: [ copy instVarAt: index put: (map at: value ifAbsent: [ value ]) ] ].
	^ copy
]

{ #category : 'private' }
LPChainCopier >> fix: aCopy [

	aCopy privSender: (map at: aCopy sender ifAbsent: [ nil ]).
	aCopy receiver: (self mapped: aCopy receiver).
	(aCopy instVarNamed: 'closureOrNil') ifNotNil: [ :block | aCopy instVarNamed: 'closureOrNil' put: (self mapped: block) ].
	1 to: aCopy stackPtr do: [ :index | aCopy at: index put: (self mapped: (aCopy at: index)) ]
]

{ #category : 'initialization' }
LPChainCopier >> initialize [

	super initialize.
	map := IdentityDictionary new.
	mode := #full
]

{ #category : 'accessing' }
LPChainCopier >> mapped: anObject [
	"What a copied slot that held anObject has to hold."

	map at: anObject ifPresent: [ :copy | ^ copy ].
	mode == #full ifFalse: [ ^ anObject ].
	anObject class == Array ifTrue: [ ^ self copyOfArray: anObject ].
	(anObject isBlock and: [ map includesKey: anObject outerContext ]) ifTrue: [ ^ self copyOfBlock: anObject ].
	(anObject isKindOf: Exception) ifTrue: [ ^ self copyOfException: anObject ].
	^ anObject
]

{ #category : 'accessing' }
LPChainCopier >> mappedIfCopied: anObject [
	"The copy of anObject when the chain's copy has one, else anObject itself. For what is
	remembered outside of the chain about one of its contexts."

	^ map at: anObject ifAbsent: [ anObject ]
]

{ #category : 'accessing' }
LPChainCopier >> mode: aSymbol [

	mode := aSymbol
]

{ #category : 'accessing' }
LPChainCopier >> replace: anObject with: another [

	map at: anObject put: another
]
