"The questions of skills/debugging/SKILL.md, asked of TCP between two processes.
Run with tools/debug/debug.sh, the initramfs of run.sh, and on the command line
console=pharo speed_ms=900000 speed_only=tcp-two-65536"
| out note machine console probe names show watched tasks |
out := Stdio stdout.
note := [ :line | out nextPutAll: line; lf; flush ].
machine := Smalltalk at: #LPMachineToDebug.
console := Smalltalk at: #LPConsoleText.
[ console contents includesSubstring: 'measuring tcp-two-65536' ] whileFalse: [ (Delay forMilliseconds: 200) wait ].
(Delay forSeconds: 15) wait.
probe := LPKernelProbe on: machine.

"Count."
names := #( 'tcp_recvmsg' 'schedule' 'tcp_write_xmit' 'tcp_gso_segment' '__skb_checksum_complete' ).
show := [ :title | | before |
	before := probe counts copy.
	(Delay forSeconds: 10) wait.
	note value: title , ': ' , (', ' join: (names collect: [ :name | name , ' ' , ((probe counts at: name) - (before at: name)) printString ])) ].
probe count: names.
show value: 'calls in 10 s'.

"Stop, and look."
probe stopAt: 'tcp_gso_segment'.
(probe waitForStop: 120 seconds) ifTrue: [ | skb |
	skb := probe arguments first.
	note value: 'tcp_gso_segment(0x' , (skb printStringBase: 16) , ', 0x' , (probe arguments second printStringBase: 16) , ')'.
	note value: '  ' , (' < ' join: (probe stack first: 8)).
	note value: '  skb->len ' , (probe uint32At: skb + 68) printString.
	"Every task, while the kernel stands."
	tasks := (machine instVarNamed: 'tasks') select: [ :each | each notNil and: [ each process notNil and: [ each process suspendedContext notNil ] ] ].
	tasks do: [ :each | | chain |
		chain := machine cStackFrom: each process suspendedContext.
		chain ifNotEmpty: [ note value: '  ' , each printString , ': ' , (' < ' join: (chain first: (5 min: chain size))) ] ].
	probe proceed ].

"Who writes into the first 1,024 bytes of this socket?"
probe stopAt: 'tcp_write_xmit'.
(probe waitForStop: 60 seconds) ifTrue: [ | socket writers |
	socket := probe arguments first.
	watched := probe watchFrom: socket to: socket + 1024.
	probe proceed.
	(Delay forSeconds: 2) wait.
	watched remove.
	writers := Bag new.
	watched writes do: [ :each | writers add: 'byte ' , (each key - socket) printString , ' by ' , each value first ].
	note value: watched writes size printString , ' writes into the socket in 2 s'.
	(writers sortedCounts first: (6 min: writers asSet size)) do: [ :each | note value: '  ' , each key printString , ' times ' , each value ] ].
probe count: names.
show value: 'after going on'.

"Change a function while the connection is open."
probe replace: 'validate_xmit_skb' with: [ :skb :dev | skb ].
show value: 'validate_xmit_skb replaced'.
probe remove.
note value: (console contents lines last)
