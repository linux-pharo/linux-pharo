"Translate the kernel named by LINUX_PHARO_BITCODE with the layout table named by
LINUX_PHARO_SECTIONS, and call start_kernel on it. See boot.sh."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| out environment compiler machineClass machine note status started |
out := Stdio stdout.
environment := OSEnvironment current.
note := [ :text | out nextPutAll: '[pharo] '; nextPutAll: text; lf; flush ].
started := Time millisecondClockValue.
compiler := L2PModuleCompiler new.
compiler
	memorySize: (environment at: 'LINUX_PHARO_MEMORY' ifAbsent: [ (64 * 1024 * 1024) printString ]) asInteger;
	layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
	machineSuperclass: LPKernelMachine;
	stubUnsupported: true.
machineClass := [ compiler compile: (L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE')) ]
	                on: L2PReadError
	                do: [ :error |
		                note value: error messageText.
		                Smalltalk exit: 2 ].
note value: machineClass selectors size printString , ' functions translated in '
	, (Time millisecondClockValue - started // 1000) printString , ' s; '
	, compiler stubbedFunctions size printString , ' could not be and stop when called'.
machine := machineClass new.
machine commandLine: (environment at: 'LINUX_PHARO_COMMAND_LINE' ifAbsent: [ '' ]).
note value: 'calling start_kernel'.
status := [
          | code |
          code := machine boot.
          note value: (code
		           ifNil: [ 'start_kernel returned' ]
		           ifNotNil: [ 'the kernel halted with ' , code printString ]).
          0 ]
	          on: Error
	          do: [ :error |
		          out lf.
		          note value: 'stopped: ' , error description.
		          (machine cStackFrom: error signalerContext) do: [ :name | note value: '  in ' , name ].
		          1 ].
Smalltalk exit: status
!
