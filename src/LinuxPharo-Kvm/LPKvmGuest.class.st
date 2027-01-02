"
I am a virtual machine. Its memory is ranges of the memory of the program that made me: the program says where they are (KVM_SET_USER_MEMORY_REGION) with addresses of its own, and I give the host the addresses where those bytes really lie. A range that leaves the program's memory is refused, so the guest cannot reach anything else of the image.

The host keeps the addresses, so the ByteArray must not move: it is pinned. When the program's memory has to grow, another ByteArray takes the place of the old one; then I tell the host the new addresses (memoryMoved), which is allowed only while no processor of mine runs.

- slots: the ranges by their numbers, each as the structure the program passed.
- processors: the LPKvmProcessors I made.
- processorMapSize: how many bytes of each can be mapped.
"
Class {
	#name : 'LPKvmGuest',
	#superclass : 'LPKvmFile',
	#instVars : [
		'slots',
		'processors',
		'processorMapSize'
	],
	#category : 'LinuxPharo-Kvm',
	#package : 'LinuxPharo-Kvm'
}

{ #category : 'requests' }
LPKvmGuest class >> numberRequests [

	^ #( 16rAE47 "KVM_SET_TSS_ADDR" 16rAE60 "KVM_CREATE_IRQCHIP" 16rAE71 "KVM_REINJECT_CONTROL" 16rAE78 "KVM_SET_BOOT_CPU_ID" )
]

{ #category : 'requests' }
LPKvmGuest class >> ownRequests [

	^ #( 16rAE03 #extension: "KVM_CHECK_EXTENSION" 16rAE41 #createProcessor: "KVM_CREATE_VCPU" 16r4020AE46 #setMemory: "KVM_SET_USER_MEMORY_REGION"
	16r4010AE67 #coalesce: "KVM_REGISTER_COALESCED_MMIO" 16r4010AE68 #coalesce: "KVM_UNREGISTER_COALESCED_MMIO" )
]

{ #category : 'requests' }
LPKvmGuest class >> structureRequests [

	^ #( 16r4008AE48 "KVM_SET_IDENTITY_MAP_ADDR" 16r4008AE61 "KVM_IRQ_LINE"
	16rC008AE67 "KVM_IRQ_LINE_STATUS" 16rC208AE62 "KVM_GET_IRQCHIP" 16r8208AE63 "KVM_SET_IRQCHIP"
	16r4040AE77 "KVM_CREATE_PIT2" 16r8070AE9F "KVM_GET_PIT2" 16r4070AEA0 "KVM_SET_PIT2"
	16r4030AE7B "KVM_SET_CLOCK" 16r8030AE7C "KVM_GET_CLOCK" 16r4020AEA5 "KVM_SIGNAL_MSI"
	#( 16r4008AE6A 8 48 ) "KVM_SET_GSI_ROUTING" )
]

{ #category : 'closing' }
LPKvmGuest >> close [

	processors copy do: [ :each | each close ].
	super close.
	thread release
]

{ #category : 'requests' }
LPKvmGuest >> coalesce: anAddress [
	"KVM_REGISTER_COALESCED_MMIO and the request that takes it back. KVM may then keep the
	guest's writes to a range in a ring behind struct kvm_run instead of stopping for each.
	The ring is one page that all processors of a guest share, and a program here has a copy
	for each. So the host is not told: the ring stays empty and every write stops the guest,
	which the program has to expect anyway, because a ring can be full."

	^ (self holds: anAddress size: 16) ifTrue: [ 0 ] ifFalse: [ self badAddress ]
]

{ #category : 'requests' }
LPKvmGuest >> createProcessor: aNumber [
	"Answer an LPKvmProcessor or a negative error number. Each has a thread of its own."

	| processorThread processorDescriptor processor error |
	processorThread := LPHostThread started.
	processorDescriptor := processorThread ioctl: descriptor request: 16rAE41 with: aNumber.
	processorDescriptor < 0 ifTrue: [
		processorThread release.
		^ processorDescriptor ].
	processor := LPKvmProcessor new
		             setDescriptor: processorDescriptor
		             thread: processorThread
		             memory: memory
		             owner: self.
	error := processor mapRun: processorMapSize.
	error < 0 ifTrue: [
		processor close.
		^ error ].
	processors add: processor.
	^ processor
]

{ #category : 'requests' }
LPKvmGuest >> extension: aNumber [

	(LPKvmSystem extensions includes: aNumber) ifFalse: [ ^ 0 ].
	^ self request: 16rAE03 with: aNumber
]

{ #category : 'initialization' }
LPKvmGuest >> initialize [

	super initialize.
	slots := Dictionary new.
	processors := OrderedCollection new
]

{ #category : 'testing' }
LPKvmGuest >> isRunning [

	^ processors anySatisfy: [ :each | each isRunning ]
]

{ #category : 'memory' }
LPKvmGuest >> memoryMoved [
	"The bytes of the program's memory are in another ByteArray now. A slot cannot get
	another address, so each is taken away and made again."

	self isAlive ifFalse: [ ^ self ].
	slots do: [ :each |
		self passSlot: (each copy
				 uint64AtOffset: 16 put: 0;
				 yourself).
		self passSlot: each ]
]

{ #category : 'memory' }
LPKvmGuest >> memoryReleased [
	"The program has ended and its bytes will belong to others: take them from the guest."

	self isAlive ifTrue: [
		slots do: [ :each |
			self passSlot: (each copy
					 uint64AtOffset: 16 put: 0;
					 yourself) ] ].
	slots := Dictionary new
]

{ #category : 'private' }
LPKvmGuest >> passSlot: aStructure [
	"Give the host the structure with the address where the bytes lie."

	| passed |
	passed := ByteArray newPinned: 32.
	passed replaceFrom: 1 to: 32 with: aStructure startingAt: 1.
	passed
		uint64AtOffset: 24
		put: (aStructure uint64AtOffset: 24) + (LPHostThread addressOf: memory bytes).
	^ self request: 16r4020AE46 withBytes: passed
]

{ #category : 'initialization' }
LPKvmGuest >> processorMapSize: aNumber [

	processorMapSize := aNumber
]

{ #category : 'private' }
LPKvmGuest >> remove: aProcessor [

	processors remove: aProcessor ifAbsent: [  ]
]

{ #category : 'requests' }
LPKvmGuest >> setMemory: anAddress [
	"struct kvm_userspace_memory_region: slot and flags, 32 bits each; the guest's address,
	the size and the program's address, 64 bits each. Size 0 takes the slot away. Of the
	flags only the one for memory the guest cannot write (2) is passed on: there is no
	request here that would read a log of written pages."

	| structure size from result |
	structure := self copyIn: 32 from: anAddress.
	structure ifNil: [ ^ self badAddress ].
	((structure uint32AtOffset: 4) bitAnd: 2 bitInvert) = 0 ifFalse: [ ^ self badArgument ].
	size := structure uint64AtOffset: 16.
	from := structure uint64AtOffset: 24.
	size = 0
		ifTrue: [ structure uint64AtOffset: 24 put: 0 ]
		ifFalse: [
			from \\ LPPinnedMemory pageSize = 0 ifFalse: [ ^ self badArgument ].
			(self holds: from size: size) ifFalse: [ ^ self badAddress ] ].
	result := self passSlot: structure.
	result < 0 ifTrue: [ ^ result ].
	size = 0
		ifTrue: [ slots removeKey: (structure uint32AtOffset: 0) ifAbsent: [  ] ]
		ifFalse: [ slots at: (structure uint32AtOffset: 0) put: structure ].
	^ result
]
