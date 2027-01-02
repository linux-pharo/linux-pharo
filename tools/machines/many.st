"Run LINUX_PHARO_MACHINES machines through LPHypervisor and check them. For many.sh, after
kernel.st, which has translated the kernel."
| environment out count initrd hypervisor guests check note read resident cpu ask answers started promptSeconds before after idle spinner commands others stopped failed |
environment := OSEnvironment current.
out := Stdio stdout.
count := (environment at: 'LINUX_PHARO_MACHINES') asInteger.
failed := 0.
note := [ :text | out nextPutAll: '[machines] '; nextPutAll: text; lf; flush ].
check := [ :what :passed |
	passed ifFalse: [ failed := failed + 1 ].
	note value: (passed ifTrue: [ 'ok      ' ] ifFalse: [ 'FAILED  ' ]) , what ].
read := [ :path | (File named: path) readStreamDo: [ :stream | (stream next: 4096) asString ] ].
resident := [
	| line |
	line := (read value: '/proc/self/status') lines detect: [ :each | each beginsWith: 'VmRSS:' ].
	(line substrings: (String with: Character space with: Character tab)) second asInteger // 1024 ].
cpu := [
	"utime and stime of this process, in the ticks of /proc, of which there are 100 in a second"
	| fields |
	fields := (((read value: '/proc/self/stat') copyAfterLast: $)) substrings: ' ').
	(fields at: 12) asInteger + (fields at: 13) asInteger ].

[
initrd := Smalltalk at: #LPInitrd.
hypervisor := Smalltalk at: #LPMachines.

"A command typed on one console, and what that console showed up to the next prompt"
ask := [ :guest :command |
	| position |
	position := guest console position.
	guest type: command , String lf.
	(guest console waitFor: '# ' after: position timeoutSeconds: 120) ifNil: [ '' ] ].
"Whether each of some guests computes a number of its own: the answer is not in what was typed"
answers := [ :some |
	some allSatisfy: [ :guest |
		(ask value: guest value: 'n=' , guest number printString , '; echo answer-$n-here')
			includesSubstring: 'answer-' , guest number printString , '-here' ] ].

Smalltalk garbageCollect.
before := resident value.
started := Time millisecondClockValue.
guests := (1 to: count) collect: [ :index |
	(hypervisor create: 'm' , index printString)
		initrd: initrd;
		start;
		yourself ].
check value: count printString , ' machines at their prompts'
	value: (guests allSatisfy: [ :each | (each console waitFor: '# ' after: 0 timeoutSeconds: 600) notNil ]).
promptSeconds := (Time millisecondClockValue - started) / 1000.0.
after := resident value.
(Delay forSeconds: 5) wait.
idle := cpu value.
(Delay forSeconds: 10) wait.
idle := cpu value - idle.

check value: 'each answers a command on its own console' value: (answers value: guests).

stopped := guests first: (3 min: (count - 1)).
check value: stopped size printString , ' stopped by asking, each with exit code 0'
	value: (stopped allSatisfy: [ :each | each stop = 0 ]).
others := guests allButFirst: stopped size.
check value: 'the other ' , others size printString , ' answer' value: (answers value: others).

others size >= 2 ifTrue: [
	spinner := others first.
	spinner type: 'while :; do :; done' , String lf.
	(Delay forSeconds: 2) wait.
	started := Time millisecondClockValue.
	check value: 'one computes without end and the others answer' value: (answers value: others allButFirst).
	note value: 'answering ' , (others size - 1) printString , ' took ' , (Time millisecondClockValue - started) printString , ' ms'.
	check value: 'the one that computes has written no prompt since'
		value: (spinner console waitFor: '# ' after: spinner console position timeoutSeconds: 1) isNil.
	check value: 'and its power can be cut' value: spinner kill = 137 ].

"Commands, each in a machine of its own, started by the agent"
commands := [ :name :command |
	(hypervisor create: name)
		initrd: initrd;
		command: command;
		start;
		yourself ].
[ | guest |
guest := commands value: 'seven' value: #( 'sh' '-c' 'n=12; echo "it''s $n"; exit 7' ).
check value: 'a command ends the machine with its exit status'
	value: (guest waitTimeoutSeconds: 300) = 7.
check value: 'and its console holds what it wrote: ' , guest console contents trimBoth printString
	value: guest output = ('it''s 12' , String lf) ] value.
[ | guest |
guest := commands value: 'handler' value: #( 'sh' '-c' 'trap "exit 9" TERM; echo ready; while :; do sleep 1; done' ).
check value: 'a command with a handler for SIGTERM is running'
	value: (guest console waitFor: 'ready' , String lf after: 0 timeoutSeconds: 120) notNil.
(Delay forSeconds: 2) wait.
started := Time millisecondClockValue.
[ | other |
other := guest newProcess: #( 'sh' ).
other terminal: true; takesInput: true; start.
check value: 'another shell in the same machine has a terminal'
	value: (other console waitFor: '# ' after: 0 timeoutSeconds: 120) notNil.
other type: 'echo $((6 * 7)); tty; kill -0 1 && exit 5' , String lf.
check value: 'and sees the command as process 1' value: (other waitTimeoutSeconds: 60) = 5.
check value: 'and wrote: ' , other console contents printString
	value: (other console contents includesSubstring: '42' , String crlf , '/dev/pts/0') ] value.
started := Time millisecondClockValue.
check value: 'asked to stop, its handler ends it (9)' value: (guest stopTimeoutSeconds: 60) = 9.
check value: 'within 30 seconds' value: Time millisecondClockValue - started < 30000 ] value.
[ | guest |
guest := commands value: 'sleeper' value: #( 'sleep' '600' ).
check value: 'a command that sleeps is running' value: (guest waitTimeoutSeconds: 5) isNil.
check value: 'asked to stop, it has no handler and the power is cut (137)' value: (guest stopTimeoutSeconds: 3) = 137 ] value.
[ | guest |
guest := commands value: 'missing' value: #( 'no-such-command' ).
check value: 'a command that does not exist is 127' value: (guest waitTimeoutSeconds: 300) = 127 ] value.
[ | guest |
guest := commands value: 'quick' value: #( 'true' ).
check value: 'a command that ends at once with success is 0' value: (guest waitTimeoutSeconds: 300) = 0 ] value.

note value: 'machines at their prompts: ' , count printString.
note value: 'resident memory: ' , before printString , ' MiB before the first machine, ' , after printString
	, ' MiB with all of them, ' , (((after - before) / count) roundTo: 0.1) printString , ' MiB for each'.
note value: 'from the first start to the last prompt: ' , (promptSeconds roundTo: 0.1) printString , ' s'.
note value: 'CPU time of the VM in 10 s with nothing typed: ' , (idle / 100.0) printString , ' s'.
guests do: [ :each | each kill ].
Smalltalk exit: (failed = 0 ifTrue: [ 0 ] ifFalse: [ 1 ]) ]
	on: Error
	do: [ :error |
		out nextPutAll: error description; lf; nextPutAll: error signalerContext stackTraceString; lf; flush.
		Smalltalk exit: 2 ]
!
