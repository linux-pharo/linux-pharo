"Translate the kernel as tools/boot/boot.st does, then ask the VM about every translated
 method (primitive 216): is it one the JIT takes, and does the JIT refuse it as too big.
 Nothing is booted."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| out environment compiler machineClass flags refused started methods sizeOf |
out := Stdio stdout.
environment := OSEnvironment current.
compiler := L2PModuleCompiler new.
compiler
	memorySize: 64 * 1024 * 1024;
	layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
	machineSuperclass: LPKernelMachine;
	stubUnsupported: true.
machineClass := compiler compile: (L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE')).
CompiledMethod compile: 'l2pXray
	<primitive: 216>
	^ -1' classified: 'probe'.
sizeOf := [ :method | method endPC - method initialPC + 1 ].
methods := machineClass methods.
started := Time millisecondClockValue.
flags := Bag new.
refused := OrderedCollection new.
methods do: [ :method | | answer |
	"A copy is a new object, so a method the JIT takes always answers with bit 8 (it
	 refers to a young object); 1 alone then means that the JIT refused it."
	answer := method copy l2pXray.
	flags add: answer.
	(answer bitAnd: 8) = 0 ifTrue: [ refused add: answer -> method ] ].
out nextPutAll: 'xray methods '; print: methods size; nextPutAll: ' in ms '; print: Time millisecondClockValue - started; lf.
flags asSet asSortedCollection do: [ :answer |
	out nextPutAll: 'xray answer '; print: answer; nextPutAll: ' methods '; print: (flags occurrencesOf: answer); lf ].
out nextPutAll: 'xray bytecode bytes of all methods '; print: (methods inject: 0 into: [ :sum :method | sum + (sizeOf value: method) ]); lf.
#( 500 1000 1500 2000 2175 ) do: [ :bound |
	out nextPutAll: 'xray methods over '; print: bound; nextPutAll: ' bytecode bytes '; print: (methods count: [ :method | (sizeOf value: method) > bound ]); lf ].
(refused asSortedCollection: [ :a :b | (sizeOf value: a value) >= (sizeOf value: b value) ]) do: [ :each |
	out nextPutAll: 'refused '; print: each key; nextPutAll: ' '; nextPutAll: each value selector; nextPutAll: ' bytes '; print: (sizeOf value: each value);
		nextPutAll: ' literals '; print: each value numLiterals; lf ].
out flush.
Smalltalk exit: 0
!
