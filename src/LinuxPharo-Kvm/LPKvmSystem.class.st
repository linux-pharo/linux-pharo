"
I am /dev/kvm, opened: I say what the host's KVM can do and make virtual machines.

	system := LPKvmSystem openOn: (LPPinnedMemory new: 16r10000).
	system isInteger ifTrue: [ ""a negative error number: no such device, or not allowed"" ].
	guest := system createGuest: 0
"
Class {
	#name : 'LPKvmSystem',
	#superclass : 'LPKvmFile',
	#category : 'LinuxPharo-Kvm',
	#package : 'LinuxPharo-Kvm'
}

{ #category : 'requests' }
LPKvmSystem class >> extensions [
	"The capabilities (KVM_CAP_...) that I pass on. Every other one is answered with 0, not
	there, because the requests that belong to it are not listed in my classes."

	^ #( 0 "IRQCHIP" 1 "HLT" 3 "USER_MEMORY" 4 "SET_TSS_ADDR" 7 "EXT_CPUID" 8 "CLOCKSOURCE"
	9 "NR_VCPUS" 10 "NR_MEMSLOTS" 11 "PIT" 12 "NOP_IO_DELAY" 14 "MP_STATE" 15 "COALESCED_MMIO" 16 "SYNC_MMU"
	21 "DESTROY_MEMORY_REGION_WORKS" 22 "USER_NMI" 23 "SET_GUEST_DEBUG" 24 "REINJECT_CONTROL"
	25 "IRQ_ROUTING" 26 "IRQ_INJECT_STATUS" 30 "JOIN_MEMORY_REGIONS_WORKS" 33 "PIT2" 34 "SET_BOOT_CPU_ID"
	35 "PIT_STATE2" 37 "SET_IDENTITY_MAP_ADDR" 39 "ADJUST_CLOCK" 40 "INTERNAL_ERROR_DATA"
	41 "VCPU_EVENTS" 50 "DEBUGREGS" 55 "XSAVE" 56 "XCRS" 60 "TSC_CONTROL" 61 "GET_TSC_KHZ"
	66 "MAX_VCPUS" 72 "TSC_DEADLINE_TIMER" 77 "SIGNAL_MSI" 81 "READONLY_MEM" 136 "IMMEDIATE_EXIT" )
]

{ #category : 'requests' }
LPKvmSystem class >> numberRequests [

	^ #( 16rAE00 "KVM_GET_API_VERSION" 16rAE04 "KVM_GET_VCPU_MMAP_SIZE" )
]

{ #category : 'instance creation' }
LPKvmSystem class >> openOn: aMemory [
	"Answer a new one, or the negative number of the error with which the host refused."

	| thread descriptor |
	thread := LPHostThread started.
	descriptor := thread open: self path.
	descriptor < 0 ifTrue: [
		thread release.
		^ descriptor ].
	^ self new setDescriptor: descriptor thread: thread memory: aMemory owner: nil
]

{ #category : 'requests' }
LPKvmSystem class >> ownRequests [

	^ #( 16rAE01 #createGuest: "KVM_CREATE_VM" 16rAE03 #extension: "KVM_CHECK_EXTENSION" )
]

{ #category : 'accessing' }
LPKvmSystem class >> path [

	^ '/dev/kvm'
]

{ #category : 'requests' }
LPKvmSystem class >> structureRequests [

	^ #( #( 16rC004AE02 4 4 ) "KVM_GET_MSR_INDEX_LIST" #( 16rC008AE05 8 40 ) "KVM_GET_SUPPORTED_CPUID" )
]

{ #category : 'closing' }
LPKvmSystem >> close [
	"My guests go on: they have threads and descriptors of their own."

	super close.
	thread release
]

{ #category : 'requests' }
LPKvmSystem >> createGuest: aType [
	"Answer an LPKvmGuest or a negative error number."

	| guestThread guestDescriptor |
	aType = 0 ifFalse: [ ^ self badArgument ].
	guestDescriptor := self request: 16rAE01 with: 0.
	guestDescriptor < 0 ifTrue: [ ^ guestDescriptor ].
	guestThread := LPHostThread started.
	^ LPKvmGuest new
		  setDescriptor: guestDescriptor thread: guestThread memory: memory owner: self;
		  processorMapSize: self processorMapSize;
		  yourself
]

{ #category : 'requests' }
LPKvmSystem >> extension: aNumber [

	(self class extensions includes: aNumber) ifFalse: [ ^ 0 ].
	^ self request: 16rAE03 with: aNumber
]

{ #category : 'accessing' }
LPKvmSystem >> processorMapSize [
	"How many bytes of a processor can be mapped."

	^ self request: 16rAE04 with: 0
]
