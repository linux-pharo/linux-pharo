"
I am one row of a switch's table: which packets I am for, what is done with them, and how many there have been.

- priority: of all the rules that match a packet, the one with the highest priority is used, and only that one.
- conditions: fields of VSPacket with the value each must have. A rule without conditions matches every packet.
- actions: what happens to a packet, in order. No actions: it is dropped.

	(VSRule priority: 100)
		where: #protocol is: 6;
		where: #destinationPort is: 80;
		do: (VSOutput to: port)
"
Class {
	#name : 'VSRule',
	#superclass : 'Object',
	#instVars : [
		'priority',
		'conditions',
		'actions',
		'frames',
		'bytes'
	],
	#category : 'VirtualSwitch',
	#package : 'VirtualSwitch'
}

{ #category : 'instance creation' }
VSRule class >> priority: anInteger [

	^ self new setPriority: anInteger
]

{ #category : 'accessing' }
VSRule >> actions [

	^ actions
]

{ #category : 'accessing' }
VSRule >> actions: aCollection [
	"Everything that matches me from now on is handled like this."

	actions := aCollection asArray
]

{ #category : 'accessing' }
VSRule >> bytes [

	^ bytes
]

{ #category : 'switching' }
VSRule >> count: aPacket [

	frames := frames + 1.
	bytes := bytes + aPacket size
]

{ #category : 'building' }
VSRule >> do: anAction [
	"Add an action behind those I have."

	actions := actions copyWith: anAction
]

{ #category : 'accessing' }
VSRule >> frames [

	^ frames
]

{ #category : 'initialization' }
VSRule >> initialize [

	super initialize.
	priority := 0.
	conditions := #(  ).
	actions := #(  ).
	frames := bytes := 0
]

{ #category : 'switching' }
VSRule >> matches: aPacket [

	conditions do: [ :each | (aPacket perform: each key) = each value ifFalse: [ ^ false ] ].
	^ true
]

{ #category : 'printing' }
VSRule >> printConditionsOn: aStream [

	conditions ifEmpty: [ ^ aStream << 'any' ].
	conditions
		do: [ :each | aStream << each key << '=' << (self printValue: each) ]
		separatedBy: [ aStream space ]
]

{ #category : 'printing' }
VSRule >> printOn: aStream [
	"One row: the priority, the conditions, the actions, the counts"

	aStream << priority printString << ' '.
	self printConditionsOn: aStream.
	aStream << ' -> '.
	actions
		ifEmpty: [ aStream << 'drop' ]
		ifNotEmpty: [
			actions do: [ :each | aStream << each printString ] separatedBy: [ aStream << ', ' ] ].
	aStream << ': ' << frames printString << ' frames, ' << bytes printString << ' bytes'
]

{ #category : 'printing' }
VSRule >> printValue: aCondition [

	| value |
	value := aCondition value.
	(#( source destination ) includes: aCondition key) ifTrue: [ ^ VSPacket printHardwareAddress: value ].
	(#( sourceAddress destinationAddress ) includes: aCondition key) ifTrue: [ ^ VSPacket printInternetAddress: value ].
	aCondition key = #etherType ifTrue: [ ^ '0x' , (value printPaddedWith: $0 to: 4 base: 16) ].
	^ value isString ifTrue: [ value ] ifFalse: [ value printString ]
]

{ #category : 'accessing' }
VSRule >> priority [

	^ priority
]

{ #category : 'initialization' }
VSRule >> setPriority: anInteger [

	priority := anInteger
]

{ #category : 'building' }
VSRule >> where: aField is: aValue [
	"Only packets whose aField, a selector of VSPacket, answers aValue"

	conditions := conditions copyWith: aField -> aValue
]
