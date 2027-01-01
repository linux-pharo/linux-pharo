"
I am a machine that runs Linux as a node for gns3-pharo (https://github.com/linux-pharo/gns3-pharo): I understand what its NLCompute sends to nodes. I do not need its classes.

	compute nodeType: 'linux' madeBy: [ :name :properties |
		LPNetworkNode kernel: kernelClass initrd: bytes name: name properties: properties ]

Properties: address, such as '10.0.0.1', mac_address, such as '02:00:00:00:00:01', and mtu, 1500 unless it says something else.

I can be asked to 'ping' an address, which answers milliseconds or nil, and to 'run' a command within some seconds, which answers what the console has shown. Both type on the console.
"
Class {
	#name : 'LPNetworkNode',
	#superclass : 'Object',
	#instVars : [
		'host'
	],
	#category : 'LinuxPharo-Network',
	#package : 'LinuxPharo-Network'
}

{ #category : 'instance creation' }
LPNetworkNode class >> kernel: aKernelClass initrd: aByteArray name: aString properties: aDictionary [

	| hardwareAddress |
	hardwareAddress := ByteArray withAll: (((aDictionary at: 'mac_address') substrings: ':') collect: [ :each |
			                    Integer readFrom: each base: 16 ]).
	^ self new setHost: (LPNetworkHost
			   kernel: aKernelClass
			   name: aString
			   address: (aDictionary at: 'address')
			   hardwareAddress: hardwareAddress
			   initrd: aByteArray
			   mtu: (aDictionary at: 'mtu' ifAbsent: [ 1500 ]))
]

{ #category : 'requests' }
LPNetworkNode >> answer: aRequest with: anArray [

	aRequest = 'ping' ifTrue: [ ^ self isStarted ifTrue: [ host ping: anArray first ] ].
	aRequest = 'run' ifTrue: [ ^ host run: anArray first timeout: anArray second ].
	^ self error: 'A Linux machine does not know how to ' , aRequest
]

{ #category : 'console' }
LPNetworkNode >> console [

	^ host console
]

{ #category : 'accessing' }
LPNetworkNode >> host [

	^ host
]

{ #category : 'testing' }
LPNetworkNode >> isStarted [

	^ host machine notNil and: [ host machine isRunning ]
]

{ #category : 'ports' }
LPNetworkNode >> port: anInteger [

	^ host networkDevice
]

{ #category : 'ports' }
LPNetworkNode >> portCount [

	^ 1
]

{ #category : 'initialization' }
LPNetworkNode >> setHost: aHost [

	host := aHost
]

{ #category : 'running' }
LPNetworkNode >> start [

	self isStarted ifFalse: [ host start ]
]

{ #category : 'running' }
LPNetworkNode >> stop [

	host stop
]

{ #category : 'console' }
LPNetworkNode >> type: aString [

	host machine type: aString
]
