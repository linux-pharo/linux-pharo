"Translate the kernel, boot it to the prompt of busybox's shell and give it four jobs to do:
 a loop of 10,000 rounds, grep -c in 267 KB, ls / a hundred times and /bin/true ten times. One line for each:
 MEASURED <name> <ms of the processor, the thread of the VM> <ms of the clock>; for the jobs
 the median of nine rounds. Read after llvm2pharo's load.st."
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
	('true10' -> 'for i in 0 1 2 3 4 5 6 7 8 9; do /bin/true; done') }.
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
Smalltalk exit: 0 ]
	on: Error
	do: [ :error | Stdio stdout << 'ERROR ' << error description; lf; flush. Smalltalk exit: 1 ] ] forkAt: 70
!
