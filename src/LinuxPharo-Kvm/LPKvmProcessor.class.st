"
I am a processor of a virtual machine. I have a thread of the host for myself, and KVM_RUN occupies it while the guest's code runs on the real CPU; the image goes on meanwhile.

What KVM and the program tell each other about a run is in struct kvm_run, which the program maps. The program's memory is a ByteArray, where the host cannot map anything, so the program has a copy: the bytes at mapAt: go to the host's structure before each run and come back after it. What the program changes there while I run is not seen; it stops me with a signal instead, as it has to on a real host.

	processor ioctl: 16r8090AE81 with: registers.
	processor mapAt: shared size: 12288.
	processor run

run waits. startAndThen: does not: it runs the block when the guest has stopped, and then finish answers the result. kick makes a guest that runs stop with EINTR.

- run, runSize: the address of the host's struct kvm_run and the size of what is mapped there.
- shared, sharedSize: the address and the size of the copy in the program's memory; nil without one.
- runner, stoppedBlock: the process that waits for the guest, and what it does then.
- state: #idle, #running or #stopped, which is after the run and before finish.
- result: of the last run.
- kicked: whether the signal was sent during this run, and has to be taken back.
"
Class {
	#name : 'LPKvmProcessor',
	#superclass : 'LPKvmFile',
	#instVars : [
		'run',
		'runSize',
		'shared',
		'sharedSize',
		'state',
		'result',
		'kicked',
		'runner',
		'stoppedBlock'
	],
	#category : 'LinuxPharo-Kvm',
	#package : 'LinuxPharo-Kvm'
}

{ #category : 'requests' }
LPKvmProcessor class >> numberRequests [

	^ #( 16rAE9A "KVM_NMI" 16rAEA2 "KVM_SET_TSC_KHZ" 16rAEA3 "KVM_GET_TSC_KHZ" )
]

{ #category : 'requests' }
LPKvmProcessor class >> structureRequests [

	^ #( 16r8090AE81 "KVM_GET_REGS" 16r4090AE82 "KVM_SET_REGS" 16r8138AE83 "KVM_GET_SREGS"
	16r4138AE84 "KVM_SET_SREGS" 16rC018AE85 "KVM_TRANSLATE" 16r4004AE86 "KVM_INTERRUPT"
	16r81A0AE8C "KVM_GET_FPU" 16r41A0AE8D "KVM_SET_FPU" 16r8400AE8E "KVM_GET_LAPIC"
	16r4400AE8F "KVM_SET_LAPIC" 16r8004AE98 "KVM_GET_MP_STATE" 16r4004AE99 "KVM_SET_MP_STATE"
	16r4048AE9B "KVM_SET_GUEST_DEBUG" 16r8040AE9F "KVM_GET_VCPU_EVENTS" 16r4040AEA0 "KVM_SET_VCPU_EVENTS"
	16r8080AEA1 "KVM_GET_DEBUGREGS" 16r4080AEA2 "KVM_SET_DEBUGREGS" 16r9000AEA4 "KVM_GET_XSAVE"
	16r5000AEA5 "KVM_SET_XSAVE" 16r8188AEA6 "KVM_GET_XCRS" 16r4188AEA7 "KVM_SET_XCRS"
	#( 16rC008AE88 8 16 ) "KVM_GET_MSRS" #( 16r4008AE89 8 16 ) "KVM_SET_MSRS"
	#( 16r4008AE90 8 40 ) "KVM_SET_CPUID2" #( 16rC008AE91 8 40 ) "KVM_GET_CPUID2" )
]

{ #category : 'closing' }
LPKvmProcessor >> close [
	"Not while I run: see stop."

	self isAlive ifTrue: [ run ifNotNil: [ thread unmap: run size: runSize ] ].
	run := nil.
	super close.
	thread release.
	owner remove: self
]

{ #category : 'private' }
LPKvmProcessor >> copyRunToProgram [

	(shared notNil and: [ self isAlive and: [ self holds: shared size: sharedSize ] ]) ifFalse: [ ^ self ].
	LPHostThread copy: sharedSize from: run to: (LPHostThread addressOf: memory bytes) + shared
]

{ #category : 'running' }
LPKvmProcessor >> finish [
	"After a run: copy what KVM says about it to the program. Answer 0 or a negative error number."

	state := #idle.
	kicked ifTrue: [
		self isAlive ifTrue: [ thread forgetKick ].
		kicked := false ].
	self copyRunToProgram.
	^ result
]

{ #category : 'initialization' }
LPKvmProcessor >> initialize [

	super initialize.
	state := #idle.
	kicked := false
]

{ #category : 'testing' }
LPKvmProcessor >> isRunning [

	^ state == #running
]

{ #category : 'testing' }
LPKvmProcessor >> isStopped [
	"Whether a run has ended and nobody has finished it yet."

	^ state == #stopped
]

{ #category : 'running' }
LPKvmProcessor >> kick [
	"Make the run end soon, with EINTR unless it ends by itself before."

	self isRunning ifFalse: [ ^ self ].
	kicked ifTrue: [ ^ self ].
	kicked := true.
	thread kick
]

{ #category : 'running' }
LPKvmProcessor >> lose [
	"The host's file is gone. Whoever waits for the guest hears EIO."

	self isRunning ifFalse: [ ^ self ].
	runner terminate.
	kicked := false.
	result := self badOwner.
	state := #stopped.
	stoppedBlock value
]

{ #category : 'initialization' }
LPKvmProcessor >> mapAt: anAddress size: aSize [
	"The program sees struct kvm_run, and as much of what is behind it as aSize allows, at
	anAddress from now on. Answer 0 or a negative error number."

	self isAlive ifFalse: [ ^ self badOwner ].
	(self holds: anAddress size: aSize) ifFalse: [ ^ self badAddress ].
	shared := anAddress.
	sharedSize := aSize min: runSize.
	self copyRunToProgram.
	^ 0
]

{ #category : 'initialization' }
LPKvmProcessor >> mapRun: aSize [
	"Map the host's struct kvm_run, and let nothing but kick stop a run."

	| address |
	aSize < 0 ifTrue: [ ^ aSize ].
	address := thread map: aSize of: descriptor.
	address < 0 ifTrue: [ ^ address ].
	run := address.
	runSize := aSize.
	^ self request: 16r4004AE8B withBytes: thread runSignalMask
]

{ #category : 'running' }
LPKvmProcessor >> run [
	"Run until the guest stops, and answer like finish. Only the process that asks waits."

	| stopped error |
	stopped := Semaphore new.
	error := self startAndThen: [ stopped signal ].
	error < 0 ifTrue: [ ^ error ].
	stopped wait.
	^ self finish
]

{ #category : 'accessing' }
LPKvmProcessor >> runSize [

	^ runSize
]

{ #category : 'running' }
LPKvmProcessor >> startAndThen: aBlock [
	"Start the guest and answer 0, or a negative error number when it cannot start. aBlock
	runs when the guest has stopped, in a process of the priority of the one that asks or
	the device priority, whichever is higher."

	self isAlive ifFalse: [ ^ self badOwner ].
	state == #idle ifFalse: [ ^ self badArgument ].
	shared ifNotNil: [
		(self holds: shared size: sharedSize) ifFalse: [ ^ self badAddress ].
		LPHostThread copy: sharedSize from: (LPHostThread addressOf: memory bytes) + shared to: run ].
	state := #running.
	stoppedBlock := aBlock.
	runner := [
	result := self request: 16rAE80 with: 0.
	state := #stopped.
	aBlock value ] newProcess.
	runner
		priority: (Processor activePriority max: 75);
		name: 'kvm processor';
		resume.
	^ 0
]

{ #category : 'running' }
LPKvmProcessor >> stop [
	"Whatever I am doing, make me idle, and wait for that."

	self kick.
	[ self isRunning ] whileTrue: [ (Delay forMilliseconds: 1) wait ]
]
