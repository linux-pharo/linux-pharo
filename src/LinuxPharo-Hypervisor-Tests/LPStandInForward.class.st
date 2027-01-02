"
I stand in for one way in that a gateway made.
"
Class {
	#name : 'LPStandInForward',
	#superclass : 'Object',
	#instVars : [
		'gateway',
		'port'
	],
	#category : 'LinuxPharo-Hypervisor-Tests',
	#package : 'LinuxPharo-Hypervisor-Tests'
}

{ #category : 'instance creation' }
LPStandInForward class >> gateway: aGateway port: aNumber [

	^ self new setGateway: aGateway port: aNumber
]

{ #category : 'closing' }
LPStandInForward >> close [

	gateway open remove: self ifAbsent: [  ]
]

{ #category : 'accessing' }
LPStandInForward >> port [

	^ port
]

{ #category : 'private' }
LPStandInForward >> setGateway: aGateway port: aNumber [

	gateway := aGateway.
	port := aNumber
]
