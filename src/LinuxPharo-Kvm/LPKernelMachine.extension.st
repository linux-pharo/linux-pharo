Extension { #name : 'LPKernelMachine' }

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> cInteger: anInteger [
	"A C long that may be negative, as translated code keeps it."

	^ anInteger bitAnd: 16rFFFFFFFF
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> fn_pharo_host_kvm_close: aHandle [
	"void pharo_host_kvm_close(long handle)"

	kvm close: aHandle.
	^ 0
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> fn_pharo_host_kvm_finish: aHandle [
	"long pharo_host_kvm_finish(long handle)"

	^ self cInteger: (kvm fileAt: aHandle) finish
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> fn_pharo_host_kvm_ioctl: aHandle _: aRequest _: anArgument [
	"long pharo_host_kvm_ioctl(long handle, unsigned int cmd, unsigned long arg)"

	^ self cInteger: (kvm ioctl: aHandle request: aRequest with: anArgument memory: userMemory)
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> fn_pharo_host_kvm_kick: aHandle [
	"void pharo_host_kvm_kick(long handle)"

	(kvm fileAt: aHandle) kick.
	^ 0
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> fn_pharo_host_kvm_map: aHandle _: anAddress _: aLength [
	"long pharo_host_kvm_map(long handle, unsigned long address, unsigned long len)"

	| file |
	file := kvm fileAt: aHandle.
	file memory == userMemory ifFalse: [ ^ self cInteger: file badOwner ].
	^ self cInteger: (file mapAt: anAddress size: aLength)
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> fn_pharo_host_kvm_open [
	"long pharo_host_kvm_open(void)"

	| handle |
	handle := kvm openIn: userMemory.
	"The program's bytes have moved."
	user := userMemory bytes.
	^ self cInteger: handle
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> fn_pharo_host_kvm_start: aHandle [
	"long pharo_host_kvm_start(long handle)"

	| file |
	file := kvm fileAt: aHandle.
	file memory == userMemory ifFalse: [ ^ self cInteger: file badOwner ].
	^ self cInteger: (file startAndThen: [ self raiseInterrupt: self kvmInterrupt ])
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> fn_pharo_host_kvm_stopped: aHandle [
	"int pharo_host_kvm_stopped(long handle)"

	^ (kvm fileAt: aHandle) isStopped
		  ifTrue: [ 1 ]
		  ifFalse: [ 0 ]
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> kvm [

	^ kvm
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> kvm: anLPKvm [
	"Give the programs /dev/kvm. Before the kernel starts: the driver asks once."

	kvm := anLPKvm
]

{ #category : '*LinuxPharo-Kvm' }
LPKernelMachine >> kvmInterrupt [
	"PHARO_IRQ_KVM of arch/pharo/include/asm/host.h"

	^ 3
]
