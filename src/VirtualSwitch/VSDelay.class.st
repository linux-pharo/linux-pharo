"
I hold a packet back for some milliseconds, then do with it what my own actions say. Packets that I hold for the same time keep their order.

	VSDelay milliseconds: 50 then: { VSOutput to: port }
"
Class {
	#name : 'VSDelay',
	#superclass : 'VSAction',
	#instVars : [
		'milliseconds',
		'actions'
	],
	#category : 'VirtualSwitch',
	#package : 'VirtualSwitch'
}

{ #category : 'instance creation' }
VSDelay class >> milliseconds: anInteger then: someActions [

	^ self new setMilliseconds: anInteger actions: someActions
]

{ #category : 'switching' }
VSDelay >> apply: aPacket in: aSwitch [

	aSwitch after: milliseconds do: [ actions do: [ :each | each apply: aPacket in: aSwitch ] ]
]

{ #category : 'printing' }
VSDelay >> printOn: aStream [

	aStream << 'after ' << milliseconds printString << ' ms '.
	actions do: [ :each | aStream << each printString ] separatedBy: [ aStream << ', ' ]
]

{ #category : 'initialization' }
VSDelay >> setMilliseconds: anInteger actions: someActions [

	milliseconds := anInteger.
	actions := someActions asArray
]
