"Load the packages for a network of machines and translate the kernel, for pair.sh: the
kernel's class becomes the global LPKernel, what its machines start with LPInitrd. An image
that has the kernel's class already is left as it is."
[
Smalltalk at: #LPKernel ifAbsent: [
	Metacello new
		baseline: 'LinuxPharo';
		repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
		load: #( 'debugging' ) , ((OSEnvironment current at: 'LINUX_PHARO_GROUPS' ifAbsent: [ 'network' ]) substrings: ' ') ] ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| environment |
environment := OSEnvironment current.
Smalltalk at: #LPKernel ifAbsentPut: [
	L2PModuleCompiler new
		memorySize: (environment at: 'LINUX_PHARO_MEMORY' ifAbsent: [ (64 * 1024 * 1024) printString ]) asInteger;
		layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
		machineSuperclass: LPKernelMachine;
		stubUnsupported: true;
		compile: (L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE')) ].
Smalltalk at: #LPInitrd put: ((environment at: 'LINUX_PHARO_INITRD') asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ])
!
