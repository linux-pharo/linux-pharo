"Time what the kernel pays to read and write the memory of a user program, in two forms:

	one memory   today: the program's memory is part of the kernel's ByteArray. A word is a
	             load and a store where the kernel's function stands, a block is a copy
	             inside the ByteArray (the image's memcpy), a string is a loop of
	             translated C over words (fork.c, copy_string)
	own memory   every process has a ByteArray to itself, and the kernel calls the image
	             for each of these (LPUserDoor)

for a program of 64 KiB, 1 MiB and 8 MiB. Every figure is nanoseconds for one call, the
least of five rounds of FORK_UACCESS_CALLS calls (default 1,000,000), with the time of the
empty loop taken off. See run.sh.

	FORK_PROGRAM        the bitcode of fork.c
	FORK_UACCESS_CALLS  how many calls a round makes"
| out environment calls kernelSize kernel programClass program memory megabyte least empty sink report reportFewer string stringLength |
out := Stdio stdout.
environment := OSEnvironment current.
calls := (environment at: 'FORK_UACCESS_CALLS' ifAbsent: [ '1000000' ]) asInteger.
megabyte := 1024 * 1024.
kernelSize := 32 * megabyte.
kernel := LPForkKernel newWithMemory: kernelSize.
programClass := kernel load: (L2PBitcodeReader readFile: (environment at: 'FORK_PROGRAM')).
memory := kernel memory.
program := programClass on: kernel memory: memory stackPointer: memory size - 4096 dataBase: kernel dataBase.
string := '/usr/lib/busybox/applets' asByteArray , #[ 0 ].
stringLength := string size - 1.
least := [ :block |
         | best |
         best := SmallInteger maxVal.
         5 timesRepeat: [
	         | started |
	         started := Time microsecondClockValue.
	         block value.
	         best := best min: Time microsecondClockValue - started ].
         best ].
sink := Array new: 2.
empty := least value: [
	         1 to: calls do: [ :index |
		         sink at: 1 put: 24 * megabyte + ((index bitAnd: 255) bitShift: 12).
		         sink at: 2 put: ((index bitAnd: 15) bitShift: 12) ] ].
report := [ :name :block |
          out
	          nextPutAll: ' ';
	          nextPutAll: name;
	          nextPutAll: ' ';
	          print: (((least value: block) - empty max: 0) * 1000 / calls) rounded ].
"Blocks of a page are copied a twentieth as often, and the figure is put right."
reportFewer := [ :name :block |
               out
	               nextPutAll: ' ';
	               nextPutAll: name;
	               nextPutAll: ' ';
	               print: (((least value: block) - (empty // 20) max: 0) * 1000 / (calls // 20)) rounded ].
Smalltalk garbageCollect.
{ 65536. megabyte. 8 * megabyte } do: [ :size |
	| user door kernelBase inKernelBase mask copyString |
	"The kernel's own buffers are high in its memory; in one memory the program's range is
	below them, and on its own it is the whole of another ByteArray. The addresses move by
	a page at every call, so that a call does not find the last one's bytes. The empty
	loop computes the same two addresses."
	user := ByteArray new: size.
	1 to: size by: 4096 do: [ :index | user at: index put: index \\ 251 ].
	door := LPUserDoor kernel: memory user: user.
	kernelBase := 24 * megabyte.
	inKernelBase := 8 * megabyte.
	mask := size // 4096 - 1.
	copyString := programClass selectorOf: 'copy_string'.
	1 to: size - 4096 by: 4096 do: [ :index |
		user replaceFrom: index to: index + string size - 1 with: string startingAt: 1.
		memory replaceFrom: 8 * megabyte + index to: 8 * megabyte + index + string size - 1 with: string startingAt: 1 ].
	out
		nextPutAll: 'time: user memory of ';
		print: size;
		nextPutAll: ' bytes, ns a call:'.
	report value: 'word read, one memory' value: [
		1 to: calls do: [ :index | memory uint32AtOffset: (kernelBase + ((index bitAnd: 255) bitShift: 12)) put: (memory uint32AtOffset: (inKernelBase + ((index bitAnd: mask) bitShift: 12))) ] ].
	report value: 'own' value: [
		1 to: calls do: [ :index | door fn_pharo_host_copy_from_user: (kernelBase + ((index bitAnd: 255) bitShift: 12)) _: ((index bitAnd: mask) bitShift: 12) _: 4 ] ].
	report value: '; word written, one memory' value: [
		1 to: calls do: [ :index | memory uint32AtOffset: (inKernelBase + ((index bitAnd: mask) bitShift: 12)) put: (memory uint32AtOffset: (kernelBase + ((index bitAnd: 255) bitShift: 12))) ] ].
	report value: 'own' value: [
		1 to: calls do: [ :index | door fn_pharo_host_copy_to_user: ((index bitAnd: mask) bitShift: 12) _: (kernelBase + ((index bitAnd: 255) bitShift: 12)) _: 4 ] ].
	#( 16 256 4096 ) do: [ :length |
		| times say |
		times := length > 1024
			         ifTrue: [ calls // 20 ]
			         ifFalse: [ calls ].
		say := length > 1024
			       ifTrue: [ reportFewer ]
			       ifFalse: [ report ].
		say value: '; ' , length printString , ' bytes read, one memory' value: [
			1 to: times do: [ :index | program fn_memcpy: (kernelBase + ((index bitAnd: 255) bitShift: 12)) _: (inKernelBase + ((index bitAnd: mask) bitShift: 12)) _: length ] ].
		say value: 'own' value: [
			1 to: times do: [ :index | door fn_pharo_host_copy_from_user: (kernelBase + ((index bitAnd: 255) bitShift: 12)) _: ((index bitAnd: mask) bitShift: 12) _: length ] ].
		say value: '; ' , length printString , ' bytes written, one memory' value: [
			1 to: times do: [ :index | program fn_memcpy: (inKernelBase + ((index bitAnd: mask) bitShift: 12)) _: (kernelBase + ((index bitAnd: 255) bitShift: 12)) _: length ] ].
		say value: 'own' value: [
			1 to: times do: [ :index | door fn_pharo_host_copy_to_user: ((index bitAnd: mask) bitShift: 12) _: (kernelBase + ((index bitAnd: 255) bitShift: 12)) _: length ] ] ].
	report value: '; string of ' , stringLength printString , ' read, one memory' value: [
		1 to: calls do: [ :index | program perform: copyString with: (kernelBase + ((index bitAnd: 255) bitShift: 12)) with: (inKernelBase + ((index bitAnd: mask) bitShift: 12)) with: 4096 ] ].
	report value: 'own' value: [
		1 to: calls do: [ :index | door fn_pharo_host_strncpy_from_user: (kernelBase + ((index bitAnd: 255) bitShift: 12)) _: ((index bitAnd: mask) bitShift: 12) _: 4096 ] ].
	out lf; flush.
	"Both forms took the same string."
	((door fn_pharo_host_strncpy_from_user: 24 * megabyte _: 4096 _: 4096) = stringLength and: [
		 (program perform: copyString with: 24 * megabyte with: 8 * megabyte + 4096 with: 4096) = stringLength ]) ifFalse: [
		out nextPutAll: 'the two ways to take a string disagree'; lf; flush ] ].
Smalltalk exit: 0
!
