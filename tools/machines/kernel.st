"Load the hypervisor and the Docker server and translate the kernel, for many.sh: the
kernel's class becomes the global LPKernel, a hypervisor for it LPMachines, and what its
machines boot with LPInitrd."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load: #( 'hypervisor' 'docker' ) , ((OSEnvironment current at: 'LINUX_PHARO_NETWORK' ifAbsent: [ '' ]) isEmpty
			ifTrue: [ #(  ) ]
			ifFalse: [ #( 'network' ) ]) ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| environment |
environment := OSEnvironment current.
Smalltalk at: #LPKernel put: (L2PModuleCompiler new
		 memorySize: (environment at: 'LINUX_PHARO_MEMORY' ifAbsent: [ (64 * 1024 * 1024) printString ]) asInteger;
		 layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
		 machineSuperclass: LPKernelMachine;
		 stubUnsupported: true;
		 compile: (L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE'))).
Smalltalk at: #LPInitrd put: ((environment at: 'LINUX_PHARO_INITRD') asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ]).
Smalltalk at: #LPMachines put: (LPHypervisor on: (Smalltalk at: #LPKernel)).
(Smalltalk at: #LPMachines) agent: ((environment at: 'LINUX_PHARO_AGENT') asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ])
!
