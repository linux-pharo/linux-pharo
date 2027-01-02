"Read and translate the kernel, and say how much of each went to the garbage collector:
 PART <name> <ms of the clock> <full collections> <their ms> <scavenges> <their ms>"
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| environment numbers part compiler module |
environment := OSEnvironment current.
numbers := [ { Time millisecondClockValue } , (#( 7 8 9 10 ) collect: [ :each | Smalltalk vm parameterAt: each ]) ].
part := [ :name :block | | before after answer |
	before := numbers value.
	answer := block value.
	after := numbers value.
	Stdio stdout << 'PART ' << name.
	after with: before do: [ :a :b | Stdio stdout << ' ' << (a - b) printString ].
	Stdio stdout lf; flush.
	answer ].
module := part value: 'read' value: [ L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE') ].
compiler := L2PModuleCompiler new.
compiler
	memorySize: 64 * 1024 * 1024;
	layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
	machineSuperclass: LPKernelMachine;
	stubUnsupported: true.
part value: 'translate' value: [ compiler compile: module ].
Smalltalk exit: 0
!
