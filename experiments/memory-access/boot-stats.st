"tools/boot/boot.st with the VM's JIT statistics printed before start_kernel and after the kernel stopped.
 Translate the kernel named by LINUX_PHARO_BITCODE with the layout table named by
LINUX_PHARO_SECTIONS, and call start_kernel on it. See boot.sh."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| out environment compiler machineClass machine note status started stats |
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
stats := [ :label |
	out nextPutAll: '[stats] '; nextPutAll: label;
		nextPutAll: ' ms '; print: Time millisecondClockValue - started;
		nextPutAll: ' code compactions '; print: (Smalltalk vm parameterAt: 62);
		nextPutAll: ' ms in them '; print: (Smalltalk vm parameterAt: 63);
		nextPutAll: ' JIT compile time '; print: ([ Smalltalk vm totalJITCompileTime ] on: Error do: [ :error | nil ]);
		nextPutAll: ' code zone bytes '; print: (Smalltalk vm parameterAt: 46); lf; flush ].
stats value: 'before start_kernel'.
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
stats value: 'after the kernel stopped'.
Smalltalk exit: status
!
