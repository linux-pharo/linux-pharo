"Run the program named by LINUX_PHARO_PROGRAM twice at once, as two instances of one class
on two LPFakeKernels that share a loader, and compare what they print. See pair.sh."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| out environment file arguments loader places kernels outputs statuses done turns ticker classes |
out := Stdio stdout.
environment := OSEnvironment current.
file := (environment at: 'LINUX_PHARO_PROGRAM') asFileReference binaryReadStream upToEnd.
arguments := (environment at: 'LINUX_PHARO_ARGUMENTS') lines.
loader := LPProgramLoader new.
outputs := { (WriteStream on: String new). (WriteStream on: String new) }.
places := #( 16r10000 16r100000 ).
kernels := places withIndexCollect: [ :address :index |
	           LPFakeKernel new
		           loader: loader;
		           dataAddress: address;
		           output: (outputs at: index);
		           yourself ].
classes := kernels collect: [ :each | each load: file ].
(classes includes: nil) ifTrue: [
	out nextPutAll: '[pharo] not a program this machine can load: LLVM bitcode or a method file, with a function _start'; lf; flush.
	Smalltalk exit: 2 ].
statuses := Array new: 2.
done := Semaphore new.
"Two processes of one priority; a third above them wakes every millisecond, and the one it
interrupts goes to the back of the queue."
kernels doWithIndex: [ :kernel :index |
	[
	statuses at: index put: ([ kernel run: arguments environment: #( 'HOME=/' 'TERM=linux' ) ]
			 on: Error
			 do: [ :error | 'stopped: ' , error description ]).
	done signal ] forkAt: Processor userBackgroundPriority ].
turns := 0.
ticker := [
          [
          (Delay forMilliseconds: 1) wait.
          turns := turns + 1 ] repeat ] forkAt: Processor userInterruptPriority.
done wait; wait.
ticker terminate.
out nextPutAll: outputs first contents; flush.
out
	nextPutAll: '[pharo] one class (';
	print: classes first selectors size;
	nextPutAll: ' functions, ';
	print: loader programs size;
	nextPutAll: ' translated), two processes, variables at ';
	print: places first;
	nextPutAll: ' and ';
	print: places second;
	nextPutAll: ', ';
	print: turns;
	nextPutAll: ' turns: '.
classes first == classes second ifFalse: [
	out nextPutAll: 'the two did not get the same class'; lf; flush.
	Smalltalk exit: 1 ].
(statuses anySatisfy: [ :each | each isString ]) ifTrue: [
	out nextPutAll: (statuses detect: [ :each | each isString ]); lf; flush.
	Smalltalk exit: 125 ].
(outputs first contents = outputs second contents and: [ statuses first = statuses second ]) ifFalse: [
	out nextPutAll: 'they differ. The second printed:'; lf; nextPutAll: outputs second contents; lf; flush.
	Smalltalk exit: 1 ].
out
	nextPutAll: 'the same ';
	print: outputs first contents size;
	nextPutAll: ' bytes, both ended with ';
	print: statuses first;
	lf;
	flush.
Smalltalk exit: 0
!
