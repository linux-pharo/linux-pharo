"Translate and start a kernel, then evaluate the script named by LINUX_PHARO_SCRIPT. See debug.sh."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load: #( 'default' 'debugging' ) ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| environment compiler machine console |
environment := OSEnvironment current.
compiler := L2PModuleCompiler new.
compiler
	memorySize: (environment at: 'LINUX_PHARO_MEMORY' ifAbsent: [ (64 * 1024 * 1024) printString ]) asInteger;
	layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
	machineSuperclass: LPKernelMachine;
	stubUnsupported: true.
machine := (compiler compile: (L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE'))) new.
machine commandLine: (environment at: 'LINUX_PHARO_COMMAND_LINE' ifAbsent: [ '' ]).
(environment at: 'LINUX_PHARO_INITRD' ifAbsent: [ '' ]) ifNotEmpty: [ :path |
	machine initrd: (path asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ]) ].
console := WriteStream on: String new.
machine output: console.
Smalltalk at: #LPMachineToDebug put: machine.
Smalltalk at: #LPConsoleText put: console.
[
machine start: 'start_kernel' withArguments: #(  ).
[ (environment at: 'LINUX_PHARO_SCRIPT') asFileReference fileIn ]
	on: Error
	do: [ :error |
		Stdio stdout nextPutAll: error description; lf; nextPutAll: error signalerContext stackTraceString; lf.
		Smalltalk exit: 1 ].
Smalltalk exit: 0 ] forkAt: 75.
Semaphore new wait
!
