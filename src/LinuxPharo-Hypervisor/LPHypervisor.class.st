"
I run many small Linux machines in one image, and keep them by name.

	hypervisor := LPHypervisor on: kernelClass.
	hypervisor agent: agentBytes.
	guest := hypervisor create: 'one'.
	guest initrd: bytes; command: #( 'uname' '-a' ).
	guest start.
	guest wait.                     ""0""
	guest console contents.         ""Linux one ...""
	guest remove.

agentBytes is the program that starts the commands of the guests (tools/machines/agent.c); guests without a command need none. kernelClass is a translated kernel, a subclass of LPKernelMachine. All guests share it, and they share my program loader: a program that many of them run is read and translated once. Each has a linear memory of its own.

Priorities. The guests run at guestPriority, below the user interface, so a guest that computes without end does not stop the image, nor whoever talks to the guests. For the guests to take turns among themselves, a process just above them wakes every few milliseconds while one of them runs: a process that is preempted goes to the back of its priority's queue.

My announcer announces LPGuestChanged. The page docs/design/hypervisor.md describes what this and LPGuest offer.
"
Class {
	#name : 'LPHypervisor',
	#superclass : 'Object',
	#instVars : [
		'kernelClass',
		'agent',
		'loader',
		'guests',
		'announcer',
		'guestPriority',
		'lastNumber',
		'lock',
		'ticker'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'instance creation' }
LPHypervisor class >> on: aKernelClass [

	^ self new setKernelClass: aKernelClass
]

{ #category : 'accessing' }
LPHypervisor >> agent [

	^ agent
]

{ #category : 'accessing' }
LPHypervisor >> agent: aByteArray [
	"The executable that is the first program of every guest with a command."

	agent := aByteArray
]

{ #category : 'accessing' }
LPHypervisor >> announcer [

	^ announcer
]

{ #category : 'guests' }
LPHypervisor >> create: aString [
	"A new guest of this name, not started."

	| guest |
	guest := lock critical: [
		         (guests includesKey: aString) ifTrue: [ LPHypervisorError signal: 'There is a guest ' , aString , ' already' ].
		         lastNumber := lastNumber + 1.
		         guests at: aString put: (LPGuest new setHypervisor: self name: aString number: lastNumber) ].
	self announce: guest state: #created.
	^ guest
]

{ #category : 'private' }
LPHypervisor >> announce: aGuest state: aSymbol [

	announcer announce: (LPGuestChanged guest: aGuest state: aSymbol)
]

{ #category : 'private' }
LPHypervisor >> guestExited: aGuest [

	lock critical: [
		(guests anySatisfy: [ :each | each isRunning ]) ifFalse: [
			ticker ifNotNil: [ ticker terminate ].
			ticker := nil ] ].
	self announce: aGuest state: #exited
]

{ #category : 'guests' }
LPHypervisor >> guestNamed: aString [

	^ self guestNamed: aString ifAbsent: [ LPHypervisorError signal: 'There is no guest ' , aString ]
]

{ #category : 'guests' }
LPHypervisor >> guestNamed: aString ifAbsent: aBlock [

	^ guests at: aString ifAbsent: aBlock
]

{ #category : 'accessing' }
LPHypervisor >> guestPriority [

	^ guestPriority
]

{ #category : 'accessing' }
LPHypervisor >> guestPriority: anInteger [
	"The priority of the tasks of the guests started from now on."

	guestPriority := anInteger
]

{ #category : 'private' }
LPHypervisor >> guestStarted: aGuest [

	lock critical: [
		ticker ifNil: [
			ticker := [ [ 10 milliSeconds wait ] repeat ]
				          forkAt: guestPriority + 1
				          named: 'hypervisor ticker' ] ].
	self announce: aGuest state: #running
]

{ #category : 'guests' }
LPHypervisor >> guests [
	"All guests, in the order they were created."

	^ lock critical: [ guests values asArray ]
]

{ #category : 'initialization' }
LPHypervisor >> initialize [

	super initialize.
	guests := OrderedDictionary new.
	announcer := Announcer new.
	loader := LPProgramLoader new.
	guestPriority := Processor userBackgroundPriority.
	lastNumber := 0.
	lock := Semaphore forMutualExclusion
]

{ #category : 'accessing' }
LPHypervisor >> kernelClass [

	^ kernelClass
]

{ #category : 'accessing' }
LPHypervisor >> loader [

	^ loader
]

{ #category : 'guests' }
LPHypervisor >> remove: aGuest [

	aGuest isRunning ifTrue: [ ^ LPHypervisorError signal: aGuest name , ' is running' ].
	lock critical: [
		(guests at: aGuest name ifAbsent: [ nil ]) == aGuest ifFalse: [ ^ self ].
		guests removeKey: aGuest name ].
	aGuest removed.
	self announce: aGuest state: #removed
]

{ #category : 'initialization' }
LPHypervisor >> setKernelClass: aKernelClass [

	kernelClass := aKernelClass
]
