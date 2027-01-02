"
I am a directory of the host, or a file, that a guest has at a place of its own. The kernel of the guest speaks 9P with a server in the image about it (protocol 9P2000.L), over the input and the output of a task of the agent that mounts it.

server answers a new server each time that it is sent value, such as an LPFileServer (package LinuxPharo-Files). A server is a console of that task (nextPutAll:from:), and gets with client: the process to send its answers to.
"
Class {
	#name : 'LPGuestVolume',
	#superclass : 'Object',
	#instVars : [
		'server',
		'serving',
		'target',
		'readOnly',
		'fileName'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'instance creation' }
LPGuestVolume class >> server: aBlock target: aString [
	"aString is the place in the guest: the path of a directory, which is made when it is not
	there."

	^ self new setServer: aBlock target: aString
]

{ #category : 'running' }
LPGuestVolume >> close [
	"The machine has ended."

	serving ifNotNil: [ serving close ].
	serving := nil
]

{ #category : 'accessing' }
LPGuestVolume >> fileName: aStringOrNil [
	"With a name, the volume is this one file of what the server serves."

	fileName := aStringOrNil
]

{ #category : 'initialization' }
LPGuestVolume >> initialize [

	super initialize.
	readOnly := false
]

{ #category : 'running' }
LPGuestVolume >> mountIn: aGuest [
	"Mount me and wait for it. Answer nil, or why it could not be."

	| process |
	serving := server value.
	process := aGuest newProcess: {
			           target.
			           (readOnly ifTrue: [ 'ro' ] ifFalse: [ '' ]).
			           (fileName ifNil: [ '' ]) }.
	process
		task: $v;
		takesInput: true;
		console: serving.
	serving client: process.
	process start.
	^ serving waitMounted ifNotNil: [ :reason | 'mounting ' , target , ': ' , reason ]
]

{ #category : 'accessing' }
LPGuestVolume >> readOnly: aBoolean [

	readOnly := aBoolean
]

{ #category : 'initialization' }
LPGuestVolume >> setServer: aBlock target: aString [

	server := aBlock.
	target := aString
]
