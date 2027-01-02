"
I am what a Linux in the image finds behind its /dev/kvm: I pass the host's on to its programs. The driver is arch/pharo/kernel/kvm.c; it asks through the machine (LPKernelMachine, protocol host - virtual machines), and knows the files I hold by numbers.

	machine kvm: LPKvm new

before the machine starts, and only then has it the device. Needs Pharo's threaded FFI, which the minimal image does not have.

- files: the LPKvmFiles by their handles.
- keepers: the LPKvmMemoryKeepers by the memories of the programs that opened the device.
"
Class {
	#name : 'LPKvm',
	#superclass : 'Object',
	#instVars : [
		'files',
		'keepers'
	],
	#category : 'LinuxPharo-Kvm',
	#package : 'LinuxPharo-Kvm'
}

{ #category : 'files' }
LPKvm >> close: aHandle [

	| file |
	file := files removeKey: aHandle ifAbsent: [ ^ self ].
	file close.
	keepers do: [ :each | each forget: file ]
]

{ #category : 'files' }
LPKvm >> fileAt: aHandle [

	^ files at: aHandle
]

{ #category : 'files' }
LPKvm >> handleFor: aFile [
	"The lowest number above 0 that names none."

	| handle |
	handle := 1.
	[ files includesKey: handle ] whileTrue: [ handle := handle + 1 ].
	files at: handle put: aFile.
	^ handle
]

{ #category : 'events' }
LPKvm >> imageOpened [
	"The host's files are gone: every request answers EIO from now on."

	self processors do: [ :each | each isAlive ifFalse: [ each lose ] ]
]

{ #category : 'initialization' }
LPKvm >> initialize [

	super initialize.
	files := Dictionary new.
	keepers := IdentityDictionary new
]

{ #category : 'requests' }
LPKvm >> ioctl: aHandle request: aRequest with: aNumber memory: aMemory [
	"Answer what the host does, or a negative error number, or a handle for what was made."

	| file result |
	file := self fileAt: aHandle.
	file memory == aMemory ifFalse: [ ^ file badOwner ].
	result := file ioctl: aRequest with: aNumber.
	result isInteger ifTrue: [ ^ result ].
	(result isKindOf: LPKvmGuest) ifTrue: [ (keepers at: aMemory) add: result ].
	^ self handleFor: result
]

{ #category : 'files' }
LPKvm >> openIn: aMemory [
	"Open /dev/kvm for the program that runs in aMemory, an LPUserMemory. Its bytes move to
	where a guest can use them, and a keeper sees to it that they stay usable."

	| file |
	file := LPKvmSystem openOn: aMemory.
	file isInteger ifTrue: [ ^ file ].
	aMemory keeper ifNil: [
		keepers at: aMemory put: LPKvmMemoryKeeper new.
		aMemory keeper: (keepers at: aMemory).
		(keepers at: aMemory) whenReleased: [ keepers removeKey: aMemory ifAbsent: [  ] ] ].
	^ self handleFor: file
]

{ #category : 'accessing' }
LPKvm >> processors [

	^ files values select: [ :each | each isKindOf: LPKvmProcessor ]
]

{ #category : 'events' }
LPKvm >> shutDown [
	"The machine has stopped. Guests stop too, and the host's files are closed."

	| dropped |
	dropped := files values.
	files := Dictionary new.
	keepers := IdentityDictionary new.
	dropped ifEmpty: [ ^ self ].
	[
	(dropped select: [ :each | each isKindOf: LPKvmProcessor ]) do: [ :each | each stop ].
	dropped do: [ :each | each close ] ] forkAt: Processor highIOPriority named: 'kvm shutdown'
]
