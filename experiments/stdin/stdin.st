"Does waiting for standard input stop the image's other processes, and does what was
written arrive at once? (docs/design/kernel-port.md, What a shell needs next)

	(sleep 3; printf ab; sleep 2; printf 'cde\n'; sleep 2) | MODE=wait BYTES=1 \
		pharo --headless Pharo.image --no-default-preferences st experiments/stdin/stdin.st

MODE=wait sends waitForData before each read, MODE=block reads at once. BYTES is how many
bytes a read asks for (default 64). For a terminal as standard input, run it under
script(1) after stty -icanon -echo. Each line on standard error has the milliseconds
since the start and the count of a process that wakes every 10 ms."
| count mode size in start note rounds |
mode := OSEnvironment current at: 'MODE' ifAbsent: [ 'wait' ].
size := (OSEnvironment current at: 'BYTES' ifAbsent: [ '64' ]) asInteger.
count := 0.
[ [ (Delay forMilliseconds: 10) wait. count := count + 1 ] repeat ] forkAt: 60.
in := Stdio stdin.
start := Time millisecondClockValue.
note := [ :text | Stdio stderr nextPutAll: mode; nextPutAll: ' t='; print: Time millisecondClockValue - start; nextPutAll: ' ticks='; print: count; nextPutAll: ' '; nextPutAll: text; lf; flush ].
note value: 'start, stdin is ' , in class name.
rounds := 0.
[ | bytes |
	mode = 'wait' ifTrue: [ in waitForData. note value: 'data is there' ].
	bytes := in next: size.
	note value: 'read ' , bytes size printString , ' bytes: ' , bytes asArray printString.
	rounds := rounds + 1.
	bytes isEmpty or: [ rounds > 12 ] ] whileFalse.
note value: 'end'.
Smalltalk exit: 0
!
