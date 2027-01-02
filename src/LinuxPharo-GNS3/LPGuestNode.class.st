"
I am a node of gns3-pharo (https://github.com/linux-pharo/gns3-pharo) that is a small Linux of a hypervisor. Its NLCompute sends me what it sends its own nodes, and I do not need its classes. In gns3-gui I am placed, linked, started and stopped, and my console opens in a telnet window.

	hypervisor := LPHypervisor on: kernelClass.
	(controller compute: 'local') nodeType: 'linux' madeBy: [ :name :properties |
		LPGuestNode hypervisor: hypervisor name: name properties: properties initrd: bytes ].

The initrd's /init has to keep a shell on the console (tools/network/gns3-init); start boots a new machine and stop cuts the power, and the console goes on across both. Properties: address, such as '10.0.0.1', and mac_address, such as '02:00:00:00:00:01'.

A cable is plugged into me, also while the machine is off. When it starts, its network device is on that cable: that is why I am the network of my guest (LPGuest>>network:).
"
Class {
	#name : 'LPGuestNode',
	#superclass : 'Object',
	#instVars : [
		'guest',
		'device',
		'receiver'
	],
	#category : 'LinuxPharo-GNS3',
	#package : 'LinuxPharo-GNS3'
}

{ #category : 'instance creation' }
LPGuestNode class >> hypervisor: aHypervisor name: aString properties: aDictionary initrd: aByteArray [

	^ self new setHypervisor: aHypervisor name: aString properties: aDictionary initrd: aByteArray
]

{ #category : 'private' }
LPGuestNode class >> freeName: aString in: aHypervisor [
	"aString as the name of a guest, which the kernel gets as its host name: only letters,
	digits, '-', '_' and '.', and a number when there is a guest of that name already."

	| base name number |
	base := aString collect: [ :each | (each isAlphaNumeric or: [ '-_.' includes: each ]) ifTrue: [ each ] ifFalse: [ $- ] ].
	name := base.
	number := 1.
	[ (aHypervisor guestNamed: name ifAbsent: [ nil ]) notNil ] whileTrue: [
		number := number + 1.
		name := base , '-' , number printString ].
	^ name
]

{ #category : 'initialization' }
LPGuestNode >> setHypervisor: aHypervisor name: aString properties: aDictionary initrd: aByteArray [

	guest := aHypervisor create: (self class freeName: aString in: aHypervisor).
	guest initrd: aByteArray; network: self.
	aDictionary at: 'address' ifPresent: [ :address | guest address: address ].
	aDictionary at: 'mac_address' ifPresent: [ :address |
		guest hardwareAddress: (ByteArray withAll: ((address substrings: ':') collect: [ :each |
				 Integer readFrom: each asUppercase base: 16 ])) ]
]

{ #category : 'accessing' }
LPGuestNode >> guest [

	^ guest
]

{ #category : 'requests' }
LPGuestNode >> answer: aRequest with: anArray [

	^ LPHypervisorError signal: 'A Linux machine does not know how to ' , aRequest , '; type on its console'
]

{ #category : 'console' }
LPGuestNode >> console [

	^ guest console contents
]

{ #category : 'console' }
LPGuestNode >> consoleAfter: aNumber [
	"How many bytes the console has, and those after the first aNumber"

	| text |
	text := guest console contentsFrom: aNumber.
	^ { aNumber + text size. text }
]

{ #category : 'console' }
LPGuestNode >> type: aString [
	"On the console. Nobody hears it while the machine is off."

	guest isRunning ifFalse: [ ^ self ].
	[ guest type: aString ]
		on: LPHypervisorError
		do: [ :error | error return: nil ]
]

{ #category : 'running' }
LPGuestNode >> isStarted [

	^ guest isRunning
]

{ #category : 'running' }
LPGuestNode >> start [

	guest isRunning ifFalse: [ guest start ]
]

{ #category : 'running' }
LPGuestNode >> stop [
	"As if the power went off"

	guest kill
]

{ #category : 'running' }
LPGuestNode >> wasDeleted [

	guest remove
]

{ #category : 'ports' }
LPGuestNode >> portCount [

	^ 1
]

{ #category : 'ports' }
LPGuestNode >> port: anInteger [

	^ self
]

{ #category : 'link' }
LPGuestNode >> link: aReceiver [
	"Who takes the frames of the machine, or nil when the cable is pulled"

	receiver := aReceiver.
	device ifNotNil: [ :current | current link: aReceiver ]
]

{ #category : 'link' }
LPGuestNode >> deliver: aFrame [
	"A frame from the cable; lost while the machine is off"

	device ifNotNil: [ :current | current deliver: aFrame ]
]

{ #category : 'network of my guest' }
LPGuestNode >> connect: aDevice named: aString [
	"The network device of a machine that starts"

	device := aDevice.
	device link: receiver.
	^ aDevice
]

{ #category : 'network of my guest' }
LPGuestNode >> disconnect: aDevice [
	"The machine of aDevice has ended."

	aDevice link: nil.
	device == aDevice ifTrue: [ device := nil ]
]
