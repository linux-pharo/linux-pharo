"Translate the kernel named by LINUX_PHARO_BITCODE with the layout table named by
LINUX_PHARO_SECTIONS, and call start_kernel on it, with the file named by
LINUX_PHARO_INITRD as its initial RAM file system. The bytes of the file named by
LINUX_PHARO_INPUT are typed on its console and followed by the end-of-file key; with
LINUX_PHARO_TERMINAL set, what is typed on standard input goes there. With LINUX_PHARO_KVM
set, the host's /dev/kvm is passed on. LINUX_PHARO_SETUP names a file with a block that
gets the machine before it starts. See boot.sh."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load: ((OSEnvironment current includesKey: 'LINUX_PHARO_KVM')
			 ifTrue: [ #( 'default' 'kvm' ) ]
			 ifFalse: [ 'default' ]) ]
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
	, compiler partlyTranslatedFunctions size printString , ' stop at an instruction that could not be, '
	, compiler stubbedFunctions size printString , ' could not be at all and stop when called'.
compiler partlyTranslatedFunctions do: [ :each |
	note value: '  stops at an instruction: ' , each name , ' (' , (', ' join: (compiler reasonsFor: each)) , ')' ].
compiler stubbedFunctions do: [ :each |
	note value: '  stops when called: ' , each name , ' (' , (', ' join: (compiler reasonsFor: each)) , ')' ].
machineClass missingSelectors ifNotEmpty: [ :missing |
	note value: missing size printString , ' things the kernel needs are defined nowhere and stop it when called: '
		, (', ' join: (missing collect: [ :each | machineClass requiredSelectors at: each ])) ].
machine := machineClass new.
machine commandLine: (environment at: 'LINUX_PHARO_COMMAND_LINE' ifAbsent: [ '' ]).
(environment at: 'LINUX_PHARO_INITRD' ifAbsent: [ '' ]) ifNotEmpty: [ :path |
	machine initrd: (path asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ]).
	note value: 'initrd: ' , machine initrd size printString , ' bytes' ].
(environment at: 'LINUX_PHARO_INPUT' ifAbsent: [ '' ]) ifNotEmpty: [ :path |
	| bytes |
	bytes := path asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ].
	machine type: bytes , #[ 4 ].
	note value: 'typed ahead: ' , bytes size printString , ' bytes and the end-of-file key' ].
(environment includesKey: 'LINUX_PHARO_TERMINAL') ifTrue: [ machine input: Stdio stdin ].
(environment includesKey: 'LINUX_PHARO_KVM') ifTrue: [
	machine kvm: (Smalltalk at: #LPKvm) new.
	note value: 'the host''s /dev/kvm is there for the programs' ].
(environment at: 'LINUX_PHARO_SETUP' ifAbsent: [ '' ]) ifNotEmpty: [ :path |
	(Smalltalk compiler evaluate: path asFileReference contents) value: machine ].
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
		          "Where in the image, and with what: the innermost methods and their arguments"
		          (error signalerContext stackOfSize: 12) do: [ :each |
			          note value: '  at ' , each printString , ' ' , ((each arguments collect: [ :argument | argument printString truncateTo: 40 ]) joinUsing: ', ') ].
		          1 ].
Smalltalk exit: status
!
