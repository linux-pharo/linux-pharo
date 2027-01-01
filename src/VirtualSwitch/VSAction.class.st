"
I am something a rule does with a packet. My subclasses answer apply:in:.
"
Class {
	#name : 'VSAction',
	#superclass : 'Object',
	#category : 'VirtualSwitch',
	#package : 'VirtualSwitch'
}

{ #category : 'testing' }
VSAction class >> isAbstract [

	^ self == VSAction
]

{ #category : 'switching' }
VSAction >> apply: aPacket in: aSwitch [
	"In the switch's process, which must not wait"

	self subclassResponsibility
]

{ #category : 'testing' }
VSAction >> isOutputTo: aPort [

	^ false
]
