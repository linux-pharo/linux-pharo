"What one call of memcpy, memset and memmove costs, by length: the functions of
lib/string.c as they are translated, next to the ones the machine answers with. The module
is the one of checks/kernel-lib, which defines the C functions; the machine's are reached
through a second class above it that defines nothing. See run.sh."
| out note compiled machine other a b time row |
out := Stdio stdout.
note := [ :text | out nextPutAll: text; lf; flush ].
compiled := (L2PModuleCompiler new memorySize: 32 * 1024 * 1024; compile: (L2PBitcodeReader readFile: (OSEnvironment current at: 'LINUX_PHARO_BITCODE'))) new.
machine := L2PMachine basicNew.
machine instVarNamed: 'memory' put: compiled memory.
a := 8 * 1024 * 1024. b := 20 * 1024 * 1024.
1 to: 8 * 1024 * 1024 do: [ :i | compiled memory at: a + i put: i \\ 251 ].
"The least time of many short batches: a batch that the machine interrupts does not count."
time := [ :batches :calls :block | | best |
	best := SmallInteger maxVal.
	block value. block value.
	batches timesRepeat: [ | t |
		t := Time microsecondClockValue. block value. best := best min: Time microsecondClockValue - t ].
	(best * 1000 / calls) asFloat ].
"Every call is written out: a place in the code that sends to both classes would look the
method up by a slower way than translated code does, which sends to one."
row := [ :batches :calls :length | | cells |
	cells := {
		time value: batches value: calls value: [ 1 to: calls do: [ :i | compiled fn_memcpy: b _: a _: length ] ].
		time value: batches value: calls value: [ 1 to: calls do: [ :i | machine fn_memcpy: b _: a _: length ] ].
		time value: batches value: calls value: [ 1 to: calls do: [ :i | compiled fn_memset: b _: 0 _: length ] ].
		time value: batches value: calls value: [ 1 to: calls do: [ :i | machine fn_memset: b _: 0 _: length ] ].
		time value: batches value: calls value: [ 1 to: calls do: [ :i | compiled fn_memset: b _: 255 _: length ] ].
		time value: batches value: calls value: [ 1 to: calls do: [ :i | machine fn_memset: b _: 255 _: length ] ].
		time value: batches value: calls value: [ 1 to: calls do: [ :i | compiled fn_memmove: b _: a _: length ] ].
		time value: batches value: calls value: [ 1 to: calls do: [ :i | machine fn_memmove: b _: a _: length ] ].
		time value: batches value: calls value: [ 1 to: calls do: [ :i | compiled fn_memmove: b + 1 _: b _: length ] ].
		time value: batches value: calls value: [ 1 to: calls do: [ :i | machine fn_memmove: b + 1 _: b _: length ] ] }.
	note value: '| ' , length printString , ' | ' , (' | ' join: (cells collect: [ :each | each printShowingDecimalPlaces: 0 ])) , ' |' ].
note value: '| Bytes | memcpy, C | machine | memset 0, C | machine | memset 255, C | machine | memmove, C | machine | memmove up by one, C | machine |'.
note value: '|---|---|---|---|---|---|---|---|---|---|---|'.
#( 0 1 2 3 4 6 8 12 13 16 24 32 64 128 ) do: [ :length | row value: 300 value: 1000 value: length ].
#( 512 4096 ) do: [ :length | row value: 100 value: 50 value: length ].
#( 65536 1048576 ) do: [ :length | row value: 9 value: 1 value: length ].
Smalltalk exit: 0
!
