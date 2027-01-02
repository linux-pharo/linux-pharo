"
I stand in for a switch: what a hypervisor asks of a network is to connect a device under a name and answer a port, and to disconnect that port.
"
Class {
	#name : 'LPStandInSwitch',
	#superclass : 'Object',
	#instVars : [
		'devices',
		'disconnected'
	],
	#category : 'LinuxPharo-Hypervisor-Tests',
	#package : 'LinuxPharo-Hypervisor-Tests'
}

{ #category : 'ports' }
LPStandInSwitch >> connect: aDevice named: aName [

	devices at: aName put: aDevice.
	aDevice link: self.
	^ aName
]

{ #category : 'accessing' }
LPStandInSwitch >> devices [

	^ devices
]

{ #category : 'ports' }
LPStandInSwitch >> disconnect: aPort [

	disconnected add: aPort
]

{ #category : 'accessing' }
LPStandInSwitch >> disconnected [

	^ disconnected
]

{ #category : 'initialization' }
LPStandInSwitch >> initialize [

	super initialize.
	devices := Dictionary new.
	disconnected := OrderedCollection new
]

{ #category : 'link' }
LPStandInSwitch >> receive: aFrame [
]
