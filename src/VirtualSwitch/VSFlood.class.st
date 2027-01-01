"
I send a packet out by every port but the one it came in by.
"
Class {
	#name : 'VSFlood',
	#superclass : 'VSAction',
	#category : 'VirtualSwitch',
	#package : 'VirtualSwitch'
}

{ #category : 'switching' }
VSFlood >> apply: aPacket in: aSwitch [

	aSwitch ports do: [ :each | each == aPacket inPort ifFalse: [ each send: aPacket ] ]
]

{ #category : 'printing' }
VSFlood >> printOn: aStream [

	aStream << 'all other ports'
]
