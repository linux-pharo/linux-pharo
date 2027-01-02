"
I am the image's end of what goes over the console of a guest that has a command. The other end is the agent, the first program of such a guest (tools/machines/agent.c, whose head describes the frames that both ends send). One of me serves one boot.

To the machine I am the stream that its console writes to. What the agent sends I hand to the LPGuestProcess it is about; everything else on the console is the kernel's, and goes to the guest's console as such.

What is sent before the agent has said that it is there waits here.
"
Class {
	#name : 'LPAgentLink',
	#superclass : 'Object',
	#instVars : [
		'guest',
		'machine',
		'processes',
		'lastNumber',
		'unread',
		'unsent',
		'closed'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'instance creation' }
LPAgentLink class >> frame: aCharacter number: anInteger contents: someBytes [

	| header size |
	size := someBytes size.
	header := ByteArray new: 8.
	header
		at: 1 put: self mark;
		at: 2 put: aCharacter asInteger;
		at: 3 put: (anInteger bitAnd: 255);
		at: 4 put: (anInteger bitShift: -8).
	0 to: 3 do: [ :index | header at: 5 + index put: ((size bitShift: -8 * index) bitAnd: 255) ].
	^ header , someBytes
]

{ #category : 'accessing' }
LPAgentLink class >> mark [
	"The first byte of a frame. The kernel's messages do not have it."

	^ 255
]

{ #category : 'instance creation' }
LPAgentLink class >> on: aGuest [

	^ self new setGuest: aGuest
]

{ #category : 'private' }
LPAgentLink >> clock [
	"The frame that tells what time it is. The kernel of the guest begins in 1970."

	| now contents |
	now := DateAndTime now.
	contents := ByteArray new: 8.
	contents
		unsignedLongAt: 1 put: now asUnixTime bigEndian: false;
		unsignedLongAt: 5 put: now nanoSecond // 1000 bigEndian: false.
	^ self class frame: $C number: 0 contents: contents
]

{ #category : 'running' }
LPAgentLink >> close [
	"The machine has ended, and every program with it."

	closed := true.
	processes values do: [ :each | each ended: 137 ]
]

{ #category : 'private' }
LPAgentLink >> connected: aNumber to: aListenerNumber [
	"The agent numbers the connections, from 32768 on."

	| process |
	process := guest newProcess: #( 'connection' ).
	process connectedTo: self number: aNumber.
	processes at: aNumber put: process.
	(processes at: aListenerNumber) listener connected: process
]

{ #category : 'writing' }
LPAgentLink >> flush [
	"The machine sends this after it has written."
]

{ #category : 'private' }
LPAgentLink >> handle: aCharacter number: anInteger contents: aString [
	"A frame has come from the agent."

	| process |
	aCharacter = $H ifTrue: [ ^ self opened ].
	aCharacter = $N ifTrue: [ ^ self connected: anInteger to: (aString asByteArray unsignedShortAt: 1 bigEndian: false) ].
	process := processes at: anInteger ifAbsent: [ ^ self ].
	aCharacter = $O ifTrue: [ ^ process console nextPutAll: aString from: #output ].
	aCharacter = $E ifTrue: [ ^ process console nextPutAll: aString from: #error ].
	aCharacter = $S ifTrue: [ ^ process hasStarted ].
	aCharacter = $Z ifTrue: [ ^ process console close ].
	aCharacter = $A ifTrue: [ ^ process inputTaken: (aString asByteArray unsignedLongAt: 1 bigEndian: false) ].
	aCharacter = $X ifTrue: [
		processes removeKey: anInteger.
		^ process ended: aString first asInteger ].
	aCharacter = $F ifTrue: [
		processes removeKey: anInteger.
		^ process failedAt: aString first reason: aString second asInteger ]
]

{ #category : 'initialization' }
LPAgentLink >> initialize [

	super initialize.
	processes := Dictionary new.
	lastNumber := 0.
	unread := ''.
	unsent := #[  ].
	closed := false
]

{ #category : 'accessing' }
LPAgentLink >> machine: aKernelMachine [

	machine := aKernelMachine
]

{ #category : 'writing' }
LPAgentLink >> nextPutAll: aString [
	"What the machine writes: frames, and between them what the kernel has to say."

	| all at mark |
	all := unread isEmpty ifTrue: [ aString ] ifFalse: [ unread , aString ].
	mark := Character value: self class mark.
	at := 1.
	[ at <= all size ] whileTrue: [
		| start size |
		start := all indexOf: mark startingAt: at.
		start = 0 ifTrue: [ start := all size + 1 ].
		start > at ifTrue: [ guest console nextPutAll: (all copyFrom: at to: start - 1) from: #kernel ].
		at := start.
		size := all size - at - 7 < 0
			        ifTrue: [ 0 ]
			        ifFalse: [ (7 to: 4 by: -1) inject: 0 into: [ :sum :index | sum * 256 + (all at: at + index) asInteger ] ].
		at + 7 + size > all size ifTrue: [
			unread := all copyFrom: at to: all size.
			^ self ].
		self
			handle: (all at: at + 1)
			number: (all at: at + 2) asInteger + ((all at: at + 3) asInteger * 256)
			contents: (all copyFrom: at + 8 to: at + 7 + size).
		at := at + 8 + size ].
	unread := ''
]

{ #category : 'private' }
LPAgentLink >> opened [
	"The agent is there, and its console passes every byte on as it is."

	| bytes |
	guest console programStarted.
	bytes := unsent.
	unsent := nil.
	self type: self clock , bytes
]

{ #category : 'sending' }
LPAgentLink >> send: aCharacter for: aProcess contents: someBytes [

	| frame |
	closed ifTrue: [ ^ self ].
	frame := self class frame: aCharacter number: aProcess number contents: someBytes.
	guest aboveTheGuests: [
		unsent
			ifNil: [ machine type: frame ]
			ifNotNil: [ unsent := unsent , frame ] ]
]

{ #category : 'initialization' }
LPAgentLink >> setGuest: aGuest [

	guest := aGuest
]

{ #category : 'sending' }
LPAgentLink >> start: aProcess [
	"Ask the agent to run the command of aProcess. The first is the guest's own: the machine
	ends with it."

	closed ifTrue: [ ^ LPHypervisorError signal: guest name , ' is not running' ].
	guest aboveTheGuests: [
		lastNumber := lastNumber \\ 32767 + 1.
		[ processes includesKey: lastNumber ] whileTrue: [ lastNumber := lastNumber \\ 32767 + 1 ].
		processes at: lastNumber put: aProcess.
		aProcess number: lastNumber ].
	aProcess listener ifNotNil: [ ^ self send: $L for: aProcess contents: aProcess command first utf8Encoded ].
	self send: $R for: aProcess contents: aProcess request
]

{ #category : 'private' }
LPAgentLink >> type: someBytes [

	guest aboveTheGuests: [ machine type: someBytes ]
]
