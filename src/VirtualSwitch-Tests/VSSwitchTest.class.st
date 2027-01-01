"
I test a switch with three devices that only send and collect frames. No machine and no kernel is needed.

The switch's process is above mine, so a frame has arrived when send: returns, unless a rule delays it.
"
Class {
	#name : 'VSSwitchTest',
	#superclass : 'TestCase',
	#instVars : [
		'switch',
		'devices',
		'ports'
	],
	#category : 'VirtualSwitch-Tests',
	#package : 'VirtualSwitch-Tests'
}

{ #category : 'frames' }
VSSwitchTest >> frameFrom: aSource to: aDestination [
	"Hardware addresses 02:00:00:00:00:aSource and so on; 255 is everybody."

	| frame |
	frame := ByteArray new: 60.
	frame replaceFrom: 1 to: 6 with: (aDestination = 255
			 ifTrue: [ #[ 255 255 255 255 255 255 ] ]
			 ifFalse: [
			 #[ 2 0 0 0 0 ] , (ByteArray with: aDestination) ]) startingAt: 1.
	frame replaceFrom: 7 to: 12 with: #[ 2 0 0 0 0 ] , (ByteArray with: aSource) startingAt: 1.
	frame at: 13 put: 16r88; at: 14 put: 16rB5.
	^ frame
]

{ #category : 'asserting' }
VSSwitchTest >> assertReceived: anArray [
	"How many frames each device has"

	self assert: (devices collect: [ :each | each frames size ]) equals: anArray
]

{ #category : 'frames' }
VSSwitchTest >> internetFrameFrom: aSource to: aDestination port: aPort [
	"TCP over IPv4 between 10.0.0.aSource, port 1000, and 10.0.0.aDestination"

	| frame |
	frame := self frameFrom: aSource to: aDestination.
	frame replaceFrom: 13 to: 38 with: #[ 8 0 16r45 0 0 46 0 0 0 0 64 6 0 0 10 0 0 0 10 0 0 0 3 232 0 0 ] startingAt: 1.
	frame at: 30 put: aSource; at: 34 put: aDestination.
	frame at: 37 put: aPort // 256; at: 38 put: aPort \\ 256.
	^ frame
]

{ #category : 'running' }
VSSwitchTest >> setUp [

	super setUp.
	switch := VSSwitch new.
	devices := (1 to: 3) collect: [ :index | VSCollector new ].
	ports := devices withIndexCollect: [ :each :index | switch connect: each named: index ]
]

{ #category : 'tests' }
VSSwitchTest >> testAddedRuleGoesBeforeLearnedOnes [

	devices first send: (self frameFrom: 1 to: 255).
	switch addRule: ((VSRule priority: 100)
			 where: #destination is: (VSPacket hardwareAddress: '02:00:00:00:00:01');
			 do: (VSOutput to: ports third)).
	devices second send: (self frameFrom: 2 to: 1).
	self assertReceived: #( 0 1 2 )
]

{ #category : 'tests' }
VSSwitchTest >> testAddresses [

	| address |
	address := VSPacket hardwareAddress: '02:00:5e:00:00:ff'.
	self assert: address equals: 16r02005E0000FF.
	self assert: (VSPacket printHardwareAddress: address) equals: '02:00:5e:00:00:ff'.
	address := VSPacket internetAddress: '10.0.1.200'.
	self assert: address equals: 16r0A0001C8.
	self assert: (VSPacket printInternetAddress: address) equals: '10.0.1.200'
]

{ #category : 'tests' }
VSSwitchTest >> testBytesArriveUnchanged [

	| frame |
	frame := self frameFrom: 1 to: 2.
	devices first send: frame.
	self assert: devices second frames first equals: frame
]

{ #category : 'tests' }
VSSwitchTest >> testCounts [

	devices first send: (self frameFrom: 1 to: 255).
	2 timesRepeat: [ devices second send: (self frameFrom: 2 to: 1) ].
	self assert: (switch rules collect: [ :each | each priority -> each frames ]) equals: { (1 -> 2). (1 -> 0). (0 -> 1) }.
	self assert: switch rules first bytes equals: 120.
	self assert: ports second framesIn equals: 2.
	self assert: ports first framesOut equals: 2.
	self assert: ports first bytesOut equals: 120
]

{ #category : 'tests' }
VSSwitchTest >> testDelayKeepsTheOrder [

	| started |
	switch addRule: ((VSRule priority: 100) do: (VSDelay milliseconds: 50 then: { (VSOutput to: ports second) })).
	started := Time millisecondClockValue.
	1 to: 5 do: [ :index | devices first send: (self frameFrom: index to: 2) ].
	self assertReceived: #( 0 0 0 ).
	5 timesRepeat: [ self assert: devices second waitForFrame ].
	self assert: Time millisecondClockValue - started >= 50.
	self assert: (devices second frames asArray collect: [ :each | each at: 12 ]) equals: #( 1 2 3 4 5 )
]

{ #category : 'tests' }
VSSwitchTest >> testDisconnectedPortIsForgotten [

	devices first send: (self frameFrom: 1 to: 255).
	switch disconnect: ports first.
	devices second send: (self frameFrom: 2 to: 1).
	self assertReceived: #( 0 1 2 )
]

{ #category : 'tests' }
VSSwitchTest >> testLearnsWhoIsWhere [
	"The first frame goes everywhere, the answer only to the sender, and so does all that follows."

	devices first send: (self frameFrom: 1 to: 2).
	self assertReceived: #( 0 1 1 ).
	devices second send: (self frameFrom: 2 to: 1).
	self assertReceived: #( 1 1 1 ).
	devices first send: (self frameFrom: 1 to: 2).
	self assertReceived: #( 1 2 1 )
]

{ #category : 'tests' }
VSSwitchTest >> testManyFramesBeforeTheSwitchRuns [
	"From a process above the switch's: they wait in the inbox, and what has no room is counted."

	| done |
	done := Semaphore new.
	[
	1 to: 1030 do: [ :index | devices first send: (self frameFrom: 1 to: 2) ].
	done signal ] forkAt: 78.
	done wait.
	self assertReceived: #( 0 1024 1024 ).
	self assert: ports first dropped equals: 6
]

{ #category : 'tests' }
VSSwitchTest >> testMovedDeviceIsFoundAgain [

	devices first send: (self frameFrom: 1 to: 255).
	devices third send: (self frameFrom: 1 to: 255).
	devices second send: (self frameFrom: 2 to: 1).
	self assertReceived: #( 1 2 2 )
]

{ #category : 'tests' }
VSSwitchTest >> testPrintTable [

	devices first send: (self frameFrom: 1 to: 255).
	self
		assert: (String streamContents: [ :stream | switch printTableOn: stream ]) lines first
		equals: '1 destination=02:00:00:00:00:01 -> port 1: 0 frames, 0 bytes'
]

{ #category : 'tests' }
VSSwitchTest >> testPulledCable [

	ports second down.
	devices first send: (self frameFrom: 1 to: 255).
	self assertReceived: #( 0 0 1 ).
	devices second send: (self frameFrom: 2 to: 255).
	self assertReceived: #( 0 0 1 ).
	self assert: ports second dropped equals: 2.
	ports second up.
	devices first send: (self frameFrom: 1 to: 255).
	self assertReceived: #( 0 1 2 )
]

{ #category : 'tests' }
VSSwitchTest >> testRuleForAPortOfTcp [

	switch addRule: ((VSRule priority: 100)
			 where: #protocol is: 6;
			 where: #destinationPort is: 80;
			 where: #destinationAddress is: (VSPacket internetAddress: '10.0.0.2')).
	devices first send: (self internetFrameFrom: 1 to: 2 port: 80).
	self assertReceived: #( 0 0 0 ).
	devices first send: (self internetFrameFrom: 1 to: 2 port: 81).
	devices first send: (self frameFrom: 1 to: 2).
	self assertReceived: #( 0 2 2 ).
	self assert: switch rules first frames equals: 1
]

{ #category : 'tests' }
VSSwitchTest >> testWhatIsNotAFrameIsDropped [

	devices first send: #[ 1 2 3 ].
	self assertReceived: #( 0 0 0 ).
	self assert: ports first dropped equals: 1
]
