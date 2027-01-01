"
I am one port of a switch. On my other side is a device, and between us there are two messages:

- the device sends me receive: with a frame, a ByteArray, that goes into the switch;
- I send the device deliver: with a frame that comes out of it.

That is all a device has to know of a switch, and all the switch knows of a device: a machine, a tunnel to another image, a test that collects frames. deliver: is sent by the switch's process, which must not wait; a device that has no room drops the frame. The bytes may be in the hands of other devices too and are not to be changed.

While I am down, no frame passes me in either direction, as if the cable were pulled.

I count what passes: in is what came from the device, out is what went to it, dropped is what was lost because I was down, the switch had no room, or the frame was not one.
"
Class {
	#name : 'VSPort',
	#superclass : 'Object',
	#instVars : [
		'switch',
		'device',
		'name',
		'up',
		'framesIn',
		'bytesIn',
		'framesOut',
		'bytesOut',
		'dropped'
	],
	#category : 'VirtualSwitch',
	#package : 'VirtualSwitch'
}

{ #category : 'accessing' }
VSPort >> bytesIn [

	^ bytesIn
]

{ #category : 'accessing' }
VSPort >> bytesOut [

	^ bytesOut
]

{ #category : 'switching' }
VSPort >> countDropped [

	dropped := dropped + 1
]

{ #category : 'switching' }
VSPort >> countIn: aPacket [

	framesIn := framesIn + 1.
	bytesIn := bytesIn + aPacket size
]

{ #category : 'accessing' }
VSPort >> device [

	^ device
]

{ #category : 'accessing' }
VSPort >> down [
	"Pull the cable."

	up := false
]

{ #category : 'accessing' }
VSPort >> dropped [

	^ dropped
]

{ #category : 'accessing' }
VSPort >> framesIn [

	^ framesIn
]

{ #category : 'accessing' }
VSPort >> framesOut [

	^ framesOut
]

{ #category : 'initialization' }
VSPort >> initialize [

	super initialize.
	up := true.
	framesIn := bytesIn := framesOut := bytesOut := dropped := 0
]

{ #category : 'testing' }
VSPort >> isUp [

	^ up
]

{ #category : 'accessing' }
VSPort >> name [

	^ name
]

{ #category : 'printing' }
VSPort >> printOn: aStream [

	aStream << 'port ' << name asString
]

{ #category : 'device' }
VSPort >> receive: aFrame [
	"From the device, in any process: aFrame goes into the switch. The bytes belong to the
	switch from now on."

	switch receive: aFrame from: self
]

{ #category : 'switching' }
VSPort >> send: aPacket [
	"From the switch: the packet goes to the device."

	up ifFalse: [ ^ self countDropped ].
	framesOut := framesOut + 1.
	bytesOut := bytesOut + aPacket size.
	device deliver: aPacket bytes
]

{ #category : 'initialization' }
VSPort >> setSwitch: aSwitch device: aDevice name: aName [

	switch := aSwitch.
	device := aDevice.
	name := aName
]

{ #category : 'accessing' }
VSPort >> up [
	"Put the cable back."

	up := true
]
