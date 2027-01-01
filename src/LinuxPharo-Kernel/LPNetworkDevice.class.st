"
I am the network device of a machine: what arch/pharo's driver (arch/pharo/kernel/net.c) talks to, and what a cable is plugged into.

Two messages lead out of the machine and into it. I send my link receive: with each frame the kernel sends, a ByteArray, and whoever carries frames sends me deliver: with each frame for the kernel. I do not know what is at the other end; a port of a VSSwitch is one possibility.

	device := LPNetworkDevice hardwareAddress: #[ 2 0 0 0 0 1 ].
	machine networkDevice: device.
	switch connect: device named: 'one'

The frames for the kernel wait in a ring until the driver takes them. When it is full a frame is lost and counted, which is what a real device does. deliver: is for one process at a time, above the machine's tasks; the driver takes frames in the machine's own. The one writes tail, the other head, so there is no lock for the other to wait at.

Checksums: the kernel leaves those of TCP and UDP to the device, and nothing between two machines can damage a frame, so nobody computes them. What takes a frame out of the image has to.

mtu is what the kernel starts with, maximumMtu how far ifconfig may raise it.
"
Class {
	#name : 'LPNetworkDevice',
	#superclass : 'Object',
	#instVars : [
		'hardwareAddress',
		'mtu',
		'maximumMtu',
		'machine',
		'link',
		'arrivals',
		'head',
		'tail',
		'dropped'
	],
	#category : 'LinuxPharo-Kernel',
	#package : 'LinuxPharo-Kernel'
}

{ #category : 'instance creation' }
LPNetworkDevice class >> hardwareAddress: aByteArray [

	^ self new
		  hardwareAddress: aByteArray;
		  yourself
]

{ #category : 'link' }
LPNetworkDevice >> deliver: aFrame [
	"From the link: aFrame is for the kernel. The bytes are only read."

	tail - head < arrivals size ifFalse: [
		dropped := dropped + 1.
		^ self ].
	arrivals at: tail \\ arrivals size + 1 put: aFrame.
	tail := tail + 1.
	machine ifNotNil: [ machine raiseInterrupt: machine networkInterrupt ]
]

{ #category : 'accessing' }
LPNetworkDevice >> dropped [
	"How many frames came while the kernel had not taken those before them"

	^ dropped
]

{ #category : 'accessing' }
LPNetworkDevice >> hardwareAddress [

	^ hardwareAddress
]

{ #category : 'accessing' }
LPNetworkDevice >> hardwareAddress: aByteArray [

	hardwareAddress := aByteArray
]

{ #category : 'initialization' }
LPNetworkDevice >> initialize [

	super initialize.
	hardwareAddress := #[ 2 0 0 0 0 1 ].
	mtu := 1500.
	maximumMtu := 65520.
	arrivals := Array new: 256.
	head := tail := dropped := 0
]

{ #category : 'accessing' }
LPNetworkDevice >> link: anObject [
	"Who carries the kernel's frames: it understands receive:. nil pulls the cable."

	link := anObject
]

{ #category : 'accessing' }
LPNetworkDevice >> machine: aMachine [

	machine := aMachine
]

{ #category : 'accessing' }
LPNetworkDevice >> maximumMtu [

	^ maximumMtu
]

{ #category : 'accessing' }
LPNetworkDevice >> maximumMtu: anInteger [

	maximumMtu := anInteger
]

{ #category : 'accessing' }
LPNetworkDevice >> mtu [

	^ mtu
]

{ #category : 'accessing' }
LPNetworkDevice >> mtu: anInteger [

	mtu := anInteger
]

{ #category : 'kernel' }
LPNetworkDevice >> take [
	"For the driver: the oldest frame that has arrived, or nil."

	| index frame |
	head < tail ifFalse: [ ^ nil ].
	index := head \\ arrivals size + 1.
	frame := arrivals at: index.
	arrivals at: index put: nil.
	head := head + 1.
	^ frame
]

{ #category : 'kernel' }
LPNetworkDevice >> transmit: aFrame [
	"From the driver: the kernel sends aFrame."

	link ifNotNil: [ :carrier | carrier receive: aFrame ]
]
