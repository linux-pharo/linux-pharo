"
I stand in for a gateway: a server asks it for its address and for ways in.
"
Class {
	#name : 'LPStandInGateway',
	#superclass : 'Object',
	#instVars : [
		'open'
	],
	#category : 'LinuxPharo-Hypervisor-Tests',
	#package : 'LinuxPharo-Hypervisor-Tests'
}

{ #category : 'accessing' }
LPStandInGateway >> address [

	^ '10.0.2.2'
]

{ #category : 'forwarding' }
LPStandInGateway >> forward: aNumber on: anAddress to: aString port: anotherNumber [

	^ open add: (LPStandInForward gateway: self port: aNumber)
]

{ #category : 'initialization' }
LPStandInGateway >> initialize [

	super initialize.
	open := OrderedCollection new
]

{ #category : 'accessing' }
LPStandInGateway >> open [

	^ open
]
