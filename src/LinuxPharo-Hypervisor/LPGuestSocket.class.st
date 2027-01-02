"
I am a Unix socket at a path in a guest that the image answers. I am added to the guest like a volume, and the agent listens at the path before the command starts. My block gets each connection, as an LPGuestProcess: what it writes to its console is what the client sends, and the console closes when the client has nothing more to send; what is typed to it goes to the client, and closeInput ends that. LPGuestStream makes a stream of it.
"
Class {
	#name : 'LPGuestSocket',
	#superclass : 'Object',
	#instVars : [
		'path',
		'block'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'instance creation' }
LPGuestSocket class >> path: aString do: aBlock [

	^ self new setPath: aString block: aBlock
]

{ #category : 'running' }
LPGuestSocket >> close [
	"The machine has ended, and its connections with it."
]

{ #category : 'running' }
LPGuestSocket >> connected: aGuestProcess [

	block value: aGuestProcess
]

{ #category : 'running' }
LPGuestSocket >> mountIn: aGuest [
	"Answer nil, or why the agent cannot listen."

	| process |
	process := aGuest newProcess: { path }.
	process listener: self.
	process start.
	^ process waitStarted ifNotNil: [ :reason | 'listening at ' , path , ': ' , reason ]
]

{ #category : 'initialization' }
LPGuestSocket >> setPath: aString block: aBlock [

	path := aString.
	block := aBlock
]
