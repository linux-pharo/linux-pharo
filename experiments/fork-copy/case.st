"Run one case of the fork experiment: translate the program, run it on an LPForkKernel
and print what it printed, how its tasks ended and what the kernel counted. See run.sh.

	FORK_PROGRAM   the bitcode of fork.c
	FORK_CASE      the program's arguments, for example: chain 100 3
	FORK_COPIER    full (default) or chain: what LPChainCopier copies
	FORK_FIRST     child (default) or parent: who runs after a fork
	FORK_EXCHANGE  0: do not copy or exchange memory, to time a switch without it
	FORK_FORM      exchange (default): copy at fork, exchange at the switch;
	               own: every process has a ByteArray to itself
	FORK_REUSE     1, with FORK_FORM=own: the memory of a process that ended is
	               the next child's, so that a fork allocates nothing
	FORK_REPEATS   how often a fork copies the chain again, to time the copy
	FORK_MEMORY    the bytes of the kernel's memory (default 4 MiB). Not used with
	               FORK_FORM=own, where a process's memory is as large as the process
	FORK_WARM      how often the case runs before the run that counts (default 2)
	FORK_XRAY      1: say which methods of the copied chain have machine code

Lines that start with note: or time: differ from run to run or from compiler to compiler."
| out environment setting words newKernel kernel programClass hasMachineCode finished started elapsed wide leastRun leastMemory |
out := Stdio stdout.
environment := OSEnvironment current.
setting := [ :name :default | environment at: name ifAbsent: [ default ] ].
words := (environment at: 'FORK_CASE') substrings.
newKernel := [
             (LPForkKernel newWithMemory: ((setting value: 'FORK_FORM' value: 'exchange') = 'own'
			       ifTrue: [ 4096 ]
			       ifFalse: [ (setting value: 'FORK_MEMORY' value: '4194304') asInteger ]))
	             copierMode: (setting value: 'FORK_COPIER' value: 'full') asSymbol;
	             childFirst: (setting value: 'FORK_FIRST' value: 'child') = 'child';
	             exchanging: (setting value: 'FORK_EXCHANGE' value: '1') = '1';
	             ownMemory: (setting value: 'FORK_FORM' value: 'exchange') = 'own';
	             reuse: (setting value: 'FORK_REUSE' value: '0') = '1';
	             yourself ].
kernel := newKernel value.
kernel chainRepeats: (setting value: 'FORK_REPEATS' value: '0') asInteger.
programClass := kernel load: (L2PBitcodeReader readFile: (environment at: 'FORK_PROGRAM')).

"Run the case before it is run for the record, without its output: the JIT compiles a
method when it is called again, so the frames a fork copies in the run that counts are
frames of machine code. A method made a moment ago is still among the young objects;
the collection moves the translated ones out of there first."
Smalltalk garbageCollect.
leastRun := leastMemory := nil.
(setting value: 'FORK_WARM' value: '2') asInteger timesRepeat: [
	| warm |
	warm := newKernel value.
	warm
		useProgramOf: kernel;
		output: (WriteStream on: String new).
	started := Time microsecondClockValue.
	warm run: { 'fork' } , words environment: #(  ).
	elapsed := Time microsecondClockValue - started.
	leastRun ifNotNil: [
		leastRun := leastRun min: elapsed.
		leastMemory := leastMemory min: warm memoryMicroseconds ].
	leastRun ifNil: [ leastRun := leastMemory := SmallInteger maxVal ] ].
"Primitive 216 answers the state of a method's machine code; bit 1 says that it has
some. It is made for the tests of the VM and compiles a method that has none, which
stopped the VM when it was asked about every method before anything had run. So it is
asked only on request, after the run, and about the methods of the copied chain."
hasMachineCode := [ :method | ((method tryPrimitive: 216 withArgs: #(  )) bitAnd: 2) ~= 0 ].
wide := ((programClass >> (programClass selectorOf: 'wide')) symbolic includesSubstring: 'inVectorAt').

out
	nextPutAll: '== ';
	nextPutAll: (' ' join: words);
	nextPutAll: ' (copier ';
	nextPutAll: (setting value: 'FORK_COPIER' value: 'full');
	nextPutAll: ', ';
	nextPutAll: (setting value: 'FORK_FIRST' value: 'child');
	nextPutAll: ' first';
	nextPutAll: ((setting value: 'FORK_EXCHANGE' value: '1') = '1'
			 ifTrue: [ '' ]
			 ifFalse: [ ', memory shared' ]);
	nextPutAll: ((setting value: 'FORK_FORM' value: 'exchange') = 'own'
			 ifTrue: [ ', a memory of its own' ]
			 ifFalse: [ '' ]);
	nextPutAll: ((setting value: 'FORK_REUSE' value: '0') = '1'
			 ifTrue: [ ', reused' ]
			 ifFalse: [ '' ]);
	nextPutAll: ')';
	lf;
	nextPutAll: 'note: wide() keeps values in a temp vector: ';
	print: wide;
	lf;
	flush.

started := Time microsecondClockValue.
finished := kernel run: { 'fork' } , words environment: #(  ).
elapsed := Time microsecondClockValue - started.

finished ifFalse: [ out nextPutAll: 'kernel: stopped after 30 seconds'; lf ].
kernel ended size > 8
	ifTrue: [
		out
			nextPutAll: 'kernel: ';
			print: kernel ended size;
			nextPutAll: ' tasks ended, ';
			print: (kernel ended count: [ :each | each status = 0 and: [ each failure isNil ] ]);
			nextPutAll: ' of them with 0';
			lf ]
	ifFalse: [
		kernel ended do: [ :each |
			out
				nextPutAll: 'kernel: task ';
				print: each pid;
				nextPutAll: ' ended with ';
				print: each status.
			each failure ifNotNil: [ :failure | out nextPutAll: ' ('; nextPutAll: failure; nextPutAll: ')' ].
			out lf ] ].
out
	nextPutAll: 'kernel: forks ';
	print: kernel forks;
	nextPutAll: ', copies of memory ';
	print: kernel copies;
	nextPutAll: ', exchanges ';
	print: kernel exchanges;
	nextPutAll: ', switches ';
	print: kernel switches;
	lf.
kernel forks > 0 ifTrue: [
	out
		nextPutAll: 'note: contexts in the last chain ';
		print: kernel chainContexts;
		nextPutAll: ', of ';
		print: kernel chainMethods size;
		nextPutAll: ' methods and blocks'.
	(setting value: 'FORK_XRAY' value: '0') = '1' ifTrue: [
		| with |
		with := kernel chainMethods select: [ :each | hasMachineCode value: each ].
		out
			nextPutAll: ', ';
			print: with size;
			nextPutAll: ' with machine code'.
		(kernel chainMethods reject: [ :each | with includes: each ]) do: [ :each |
			out
				nextPutAll: ', without: ';
				nextPutAll: each selector ] ].
	out
		nextPutAll: ', bytes copied ';
		print: kernel copiedBytes;
		nextPutAll: ', bytes exchanged ';
		print: kernel exchangedBytes;
		lf;
		nextPutAll: 'time: last chain copy ';
		print: kernel chainFirstMicroseconds;
		nextPutAll: ' us'.
	kernel chainLeastMicroseconds ifNotNil: [ :least |
		out
			nextPutAll: ', least of the repeats ';
			print: least;
			nextPutAll: ' us' ].
	out
		lf;
		nextPutAll: 'time: memory ';
		print: kernel memoryMicroseconds;
		nextPutAll: ' us, whole run ';
		print: elapsed;
		nextPutAll: ' us'.
	(leastRun notNil and: [ leastRun < SmallInteger maxVal ]) ifTrue: [
		out
			nextPutAll: '; least of the runs before, the first left out: memory ';
			print: leastMemory;
			nextPutAll: ' us, whole run ';
			print: leastRun;
			nextPutAll: ' us' ].
	out lf ].
out flush.
Smalltalk exit: 0
!
