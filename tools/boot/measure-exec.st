"Translate the kernel, boot it to the prompt of busybox's shell and give it four jobs to do:
 a loop of 10,000 rounds, grep -c in 267 KB, ls / a hundred times and /bin/true two hundred
 times. One line for each:
 MEASURED <name> <ms of the processor, the thread of the VM> <ms of the clock>; for the jobs
 the median of nine rounds. With EXEC_STAGES set, one more round of the last two with the
 clock read at the kernel's calls for executables, and lines
 STAGE <job> <stage> <ms> <times>. Read after llvm2pharo's load.st."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
(WriteStream << #MeasuredConsole) package: 'Measured'; install.
(Smalltalk at: #MeasuredConsole) compile: 'size
	^ self position'.
(Smalltalk at: #MeasuredConsole) compile: 'waitFor: aString after: from
	| deadline at |
	deadline := Time millisecondClockValue + 900000.
	[ Time millisecondClockValue < deadline ] whileTrue: [
		at := self originalContents indexOfSubCollection: aString startingAt: from + 1.
		(at > 0 and: [ at + aString size - 1 <= self position ]) ifTrue: [ ^ at ].
		(Delay forMilliseconds: 2) wait ].
	Stdio stdout << ''NO PROMPT''; lf; << self contents; lf; flush.
	Smalltalk exit: 1'.
(WriteStream << #ExecClock) slots: {  }; sharedVariables: #( Times Counts Last ); package: 'Measured'; install.
(Smalltalk at: #ExecClock) class compile: 'reset
	Times := Dictionary new. Counts := Dictionary new. Last := Time primUTCMicrosecondsClock'.
(Smalltalk at: #ExecClock) class compile: 'mark: aStage
	"What went by since the last mark belongs to aStage."
	| now |
	now := Time primUTCMicrosecondsClock.
	Times at: aStage put: (Times at: aStage ifAbsent: [ 0 ]) + now - Last.
	Counts at: aStage put: (Counts at: aStage ifAbsent: [ 0 ]) + 1.
	Last := Time primUTCMicrosecondsClock'.
(Smalltalk at: #ExecClock) class compile: 'reportFor: aJob
	(Times associations asSortedCollection: [ :a :b | a value > b value ]) do: [ :each |
		Stdio stdout << ''STAGE '' << aJob << '' '' << each key << '' '' << (each value / 1000.0 printShowingDecimalPlaces: 2) << '' '' << (Counts at: each key) printString; lf ].
	Stdio stdout flush'.
!
| environment compiler module cpu step machineClass machine console report job jobs |
environment := OSEnvironment current.
cpu := [ ('/proc/thread-self/schedstat' asFileReference readStreamDo: [ :s | s contents ]) substrings first asInteger ].
report := [ :name :used :wall |
	Stdio stdout << 'MEASURED ' << name << ' ' << (used / 1000000.0 printShowingDecimalPlaces: 1) << ' ' << (wall / 1000.0 printShowingDecimalPlaces: 1); lf; flush ].
step := [ :name :block | | wall used answer |
	wall := Time microsecondClockValue. used := cpu value.
	answer := block value.
	report value: name value: cpu value - used value: Time microsecondClockValue - wall.
	answer ].
module := step value: 'read' value: [ L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE') ].
compiler := L2PModuleCompiler new.
compiler
	memorySize: 64 * 1024 * 1024;
	layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
	machineSuperclass: LPKernelMachine;
	stubUnsupported: true.
machineClass := step value: 'translate' value: [ compiler compile: module ].
Stdio stdout << 'METHODS ' << machineClass methodDict size printString; lf; flush.
module := nil.
console := (Smalltalk at: #MeasuredConsole) on: (String new: 65536).
machine := machineClass new.
machine commandLine: 'console=pharo rdinit=/bin/sh'.
machine initrd: ((environment at: 'LINUX_PHARO_INITRD') asFileReference binaryReadStreamDo: [ :s | s upToEnd ]).
machine output: console.
jobs := {
	('loop' -> 'for a in 0 1 2 3 4 5 6 7 8 9; do for b in 0 1 2 3 4 5 6 7 8 9; do for c in 0 1 2 3 4 5 6 7 8 9; do for d in 0 1 2 3 4 5 6 7 8 9; do :; done; done; done; done').
	('grep' -> 'grep -c clocksource /bench').
	('ls100' -> 'for a in 0 1 2 3 4 5 6 7 8 9; do for b in 0 1 2 3 4 5 6 7 8 9; do ls /; done; done').
	('true200' -> 'for a in 0 1 2 3 4 5 6 7 8 9; do for b in 0 1 2 3 4 5 6 7 8 9; do /bin/true; /bin/true; done; done') }.
job := [ :line | | from used wall |
	from := console size. used := cpu value. wall := Time microsecondClockValue.
	machine type: line asByteArray , #[ 10 ].
	console waitFor: '/ # ' after: from.
	{ (cpu value - used). (Time microsecondClockValue - wall) } ].
[ [
step value: 'boot' value: [
	machine start: 'start_kernel' withArguments: #(  ).
	console waitFor: '/ # ' after: 0 ].
jobs do: [ :each | job value: each value ].
jobs do: [ :each | | times |
	times := (1 to: 9) collect: [ :round | job value: each value ].
	report
		value: each key
		value: (times collect: [ :time | time first ]) sorted fifth
		value: (times collect: [ :time | time second ]) sorted fifth ].
(environment includesKey: 'EXEC_STAGES') ifTrue: [
	| clock |
	clock := Smalltalk at: #ExecClock.
	clock reset.
	#(
		('fn_pharo_host_exec_known: a _: b' 'outside' 'known' #'fn_pharo_host_exec_known:_:')
		('fn_pharo_host_exec_probe: a _: b' 'outside' 'probe' #'fn_pharo_host_exec_probe:_:')
		('fn_pharo_host_exec_load: a _: b _: c' 'read' 'room' #'fn_pharo_host_exec_load:_:_:')
		('fn_pharo_host_exec_remember: a _: b' 'outside' 'remember' #'fn_pharo_host_exec_remember:_:')
		('fn_pharo_host_user_create: a' 'begin' 'memory' #'fn_pharo_host_user_create:')
		('fn_pharo_host_exec_place: a _: b' 'begin' 'place' #'fn_pharo_host_exec_place:_:') )
		do: [ :each |
			(LPKernelMachine canUnderstand: each fourth) ifTrue: [
				machineClass compile: each first , ' | answer | ExecClock mark: #' , each second , '. answer := super ' , each first , '. ExecClock mark: #' , each third , '. ^ answer' ] ].
	machineClass compile: 'fn_pharo_host_enter_user: a _: b
		ExecClock mark: #tables. ^ super fn_pharo_host_enter_user: a _: b'.
	LPProgramLoader compile: ((LPProgramLoader sourceCodeAt: #load:)
		copyReplaceAll: '^ lock critical: ['
		with: 'ExecClock mark: #copy. aByteArray hash. ExecClock mark: #hash. aByteArray = aByteArray copy. ExecClock mark: #copyAndCompare. ^ lock critical: [').
	jobs allButFirst allButFirst do: [ :each |
		clock reset. job value: each value. clock mark: 'outside'. clock reportFor: each key ] ].
Smalltalk exit: 0 ]
	on: Error
	do: [ :error | Stdio stdout << 'ERROR ' << error description; lf; flush. Smalltalk exit: 1 ] ] forkAt: 70
!
