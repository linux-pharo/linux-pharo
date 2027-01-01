"
I am a machine that runs Linux, as a host in a network of mininet-pharo (VNNetwork): I have a networkDevice and an address, and can ping: another host. I type on the machine's console and read what it shows, so its /init has to end in a shell with a prompt that ends in '# ' (tools/network/init).

	net := VNNetwork new.
	net hostMaker: [ :name :number | LPNetworkHost start: kernelClass name: name number: number initrd: bytes ].

The machine with the number 1 has the address 10.0.0.1 and the hardware address 02:00:00:00:00:01. It starts at once and boots while others are made. Whoever sends me something has to run above the machines' tasks, at priority 75.
"
Class {
	#name : 'LPNetworkHost',
	#superclass : 'Object',
	#instVars : [
		'name',
		'address',
		'machine',
		'console',
		'mark'
	],
	#category : 'LinuxPharo-Network',
	#package : 'LinuxPharo-Network'
}

{ #category : 'instance creation' }
LPNetworkHost class >> start: aKernelClass name: aString number: anInteger initrd: aByteArray [

	^ self start: aKernelClass name: aString number: anInteger initrd: aByteArray mtu: 1500
]

{ #category : 'instance creation' }
LPNetworkHost class >> start: aKernelClass name: aString number: anInteger initrd: aByteArray mtu: aNumber [

	^ self new
		  setKernel: aKernelClass name: aString number: anInteger initrd: aByteArray mtu: aNumber;
		  start;
		  yourself
]

{ #category : 'accessing' }
LPNetworkHost >> address [

	^ address
]

{ #category : 'console' }
LPNetworkHost >> console [
	"All that it has shown"

	^ console contents
]

{ #category : 'initialization' }
LPNetworkHost >> initialize [

	super initialize.
	console := WriteStream on: String new.
	mark := 0
]

{ #category : 'accessing' }
LPNetworkHost >> machine [

	^ machine
]

{ #category : 'accessing' }
LPNetworkHost >> name [

	^ name
]

{ #category : 'accessing' }
LPNetworkHost >> networkDevice [

	^ machine networkDevice
]

{ #category : 'pinging' }
LPNetworkHost >> ping: anAddress [
	"The milliseconds that the machine's ping shows, or nil when no answer came within two seconds"

	| text start |
	text := self run: 'ping -c 1 -W 2 ' , anAddress timeout: 120.
	start := text findString: ' time='.
	^ start = 0 ifFalse: [ Number readFrom: (text allButFirst: start + 5) ]
]

{ #category : 'printing' }
LPNetworkHost >> printOn: aStream [

	super printOn: aStream.
	aStream << ' ' << name << ' ' << address
]

{ #category : 'console' }
LPNetworkHost >> run: aCommand timeout: seconds [
	"Type aCommand and wait until the shell is ready for the next. Answer what the console has shown."

	self waitForPrompt: seconds.
	self type: aCommand.
	^ self waitForPrompt: seconds
]

{ #category : 'initialization' }
LPNetworkHost >> setKernel: aKernelClass name: aString number: anInteger initrd: aByteArray mtu: aNumber [

	| device |
	name := aString.
	address := '10.0.0.' , anInteger printString.
	device := LPNetworkDevice hardwareAddress: #[ 2 0 0 0 0 ] , (ByteArray with: anInteger).
	device mtu: aNumber.
	machine := aKernelClass new.
	machine
		commandLine: 'console=pharo ip=' , address , ':::255.255.255.0:' , name , ':eth0:off';
		initrd: aByteArray;
		networkDevice: device;
		output: console
]

{ #category : 'running' }
LPNetworkHost >> start [

	machine start: 'start_kernel' withArguments: #(  )
]

{ #category : 'console' }
LPNetworkHost >> type: aCommand [

	mark := console position.
	machine type: aCommand , String lf
]

{ #category : 'console' }
LPNetworkHost >> waitForPrompt: seconds [
	"Answer what the console has shown since the last command was typed."

	| text end |
	end := Time millisecondClockValue + (seconds * 1000).
	[
	text := console contents allButFirst: mark.
	text endsWith: '# ' ] whileFalse: [
		machine isRunning ifFalse: [
			machine wait.
			^ self error: name , ' has stopped; its console: ' , console contents ].
		Time millisecondClockValue < end ifFalse: [
			^ self error: name , ' shows no prompt; its console: ' , console contents ].
		(Delay forMilliseconds: 10) wait ].
	^ text
]
