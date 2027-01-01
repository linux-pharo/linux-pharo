"
I send a packet out by one port. Never back by the port it came in by: the sender has it already.
"
Class {
	#name : 'VSOutput',
	#superclass : 'VSAction',
	#instVars : [
		'port'
	],
	#category : 'VirtualSwitch',
	#package : 'VirtualSwitch'
}

{ #category : 'instance creation' }
VSOutput class >> to: aPort [

	^ self new setPort: aPort
]

{ #category : 'switching' }
VSOutput >> apply: aPacket in: aSwitch [

	aPacket inPort == port ifFalse: [ port send: aPacket ]
]

{ #category : 'testing' }
VSOutput >> isOutputTo: aPort [

	^ port == aPort
]

{ #category : 'printing' }
VSOutput >> printOn: aStream [

	aStream << port printString
]

{ #category : 'initialization' }
VSOutput >> setPort: aPort [

	port := aPort
]
