"Boot the kernel as tools/boot/boot.st does, and while speed.c measures, look every few
milliseconds which C functions are running: the innermost one, and every one that is on the
stack. A process above all others looks at the context of the current task. The VM switches
processes only when a method is called or a loop goes back, so a long primitive is counted
for what runs after it. The environment is that of boot.sh."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| compiled compactions environment compiler machineClass machine out line phase inner methods onStack samples sampler report status |
out := Stdio stdout.
environment := OSEnvironment current.
compiler := L2PModuleCompiler new.
compiler
	memorySize: (environment at: 'LINUX_PHARO_MEMORY') asInteger;
	layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
	machineSuperclass: LPKernelMachine;
	stubUnsupported: true.
machineClass := compiler compile: (L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE')).
"Whether a context has a frame that runs machine code: primitive 213."
Context compile: 'speedFrameFlags
	<primitive: 213>
	^ 0' classified: 'speed'.
"Tell the script what the console shows."
machineClass compile: 'fn_pharo_host_console_write: anAddress _: aLength
	(Smalltalk at: #LPConsoleTap) value: (memory copyFrom: anAddress + 1 to: anAddress + aLength) asString.
	^ super fn_pharo_host_console_write: anAddress _: aLength'.
inner := Bag new.
methods := Bag new.
onStack := Bag new.
compiled := 0.
samples := 0.
compactions := 0 -> 0.
phase := nil.
line := ''.
report := [ | show |
show := [ :title :bag |
        | sorted |
        out nextPutAll: '[sampled] ' , phase , ', ' , title; lf.
        sorted := bag sortedCounts.
        (sorted first: (40 min: sorted size)) do: [ :each |
	        out nextPutAll: '[sampled]   ' , ((each key * 1000 / samples) rounded / 10.0) printString , '% ' , each value; lf ] ].
out nextPutAll: '[sampled] ' , phase , ': ' , samples printString , ' samples; the machine code was compacted '
	, ((Smalltalk vm parameterAt: 62) - compactions key) printString , ' times in '
	, ((Smalltalk vm parameterAt: 63) - compactions value) printString , ' ms; '
	, (compiled * 100 // samples) printString , '% in machine code; '
	, (Smalltalk vm parameterAt: 64) printString , ' methods have some now'; lf.
show value: 'innermost C function' value: inner.
show value: 'innermost method' value: methods.
show value: 'on the stack' value: onStack.
show value: 'on the stack, of these the checksums' value: (onStack select: [ :each |
	(each includesSubstring: 'csum') or: [ each includesSubstring: 'checksum' ] ]).
out flush ].
Smalltalk at: #LPConsoleTap put: [ :text |
	line := line , text.
	(line includes: Character lf) ifTrue: [ | last |
		last := line substrings: String crlf.
		last do: [ :each |
			(each beginsWith: 'speed: measuring ')
				ifTrue: [
					compactions := (Smalltalk vm parameterAt: 62) -> (Smalltalk vm parameterAt: 63).
					phase := each allButFirst: 17 ]
				ifFalse: [ (phase notNil and: [ each beginsWith: 'speed: ' , phase , ' ' ]) ifTrue: [
					samples > 0 ifTrue: [ report value ].
					phase := nil.
					samples := compiled := 0.
					inner := Bag new. methods := Bag new. onStack := Bag new ] ] ].
		line := '' ] ].
machine := machineClass new.
machine commandLine: (environment at: 'LINUX_PHARO_COMMAND_LINE').
machine initrd: ((environment at: 'LINUX_PHARO_INITRD') asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ]).
sampler := [ [
           (Delay forMilliseconds: 5) wait.
           phase ifNotNil: [
	           | task process context seen first |
	           task := machine instVarNamed: 'current'.
	           process := task ifNotNil: [ task process ].
	           context := process ifNotNil: [ process suspendedContext ].
	           samples := samples + 1.
	           context
		           ifNil: [ inner add: '(no task)' ]
		           ifNotNil: [
			           (context speedFrameFlags bitAnd: 12) ~= 0 ifTrue: [ compiled := compiled + 1 ].
			           methods add: context method methodClass name , '>>' , context method selector.
			           seen := Set new.
			           first := true.
			           [ context notNil ] whileTrue: [
				           | name |
				           name := context method selector ifNil: [ '' ].
				           (name beginsWith: 'fn_') ifTrue: [
					           name := ((name allButFirst: 3) copyUpTo: $:) asString.
					           (context receiver isKindOf: LPUserProgram) ifTrue: [ name := 'program: ' , name ].
					           first ifTrue: [ inner add: name ].
					           first := false.
					           seen add: name ].
				           context := context sender ].
			           onStack addAll: seen ] ] ] repeat ] newProcess.
sampler priority: 79.
sampler resume.
status := [ machine boot. 0 ] on: Error do: [ :error | out nextPutAll: error description; lf. 1 ].
Smalltalk exit: status
!
