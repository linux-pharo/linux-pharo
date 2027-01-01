"Time copies of 64 KiB, 1 MiB, 8 MiB and 16 MiB inside the kernel's memory: by the
primitive that a ByteArray has, by the C library's memcpy, and by translated C (fork.c).
Each figure is the least of nine runs, of three for the loops. See run.sh."
| out environment kernel programClass program memory from to least scratch megabyte base |
out := Stdio stdout.
environment := OSEnvironment current.
kernel := LPForkKernel newWithMemory: (environment at: 'FORK_MEMORY') asInteger.
programClass := kernel load: (L2PBitcodeReader readFile: (environment at: 'FORK_PROGRAM')).
memory := kernel memory.
program := programClass on: kernel memory: memory stackPointer: memory size - 4096 dataBase: kernel dataBase.
megabyte := 1024 * 1024.
from := 8 * megabyte.
to := 40 * megabyte.
"Every page is touched once before anything is timed."
1 to: memory size by: 4096 do: [ :index | memory at: index put: index \\ 251 ].
scratch := ByteArray new: 16 * megabyte.
"The JIT compiles a method when it is called again."
Smalltalk garbageCollect.
#( 'copy_builtin' 'copy_words' 'exchange_words' ) do: [ :name |
	3 timesRepeat: [ program perform: (programClass selectorOf: name) with: to with: from with: 4096 ] ].
"For the C library's memcpy, called through the FFI: the address of the first byte of
the memory, which must then not be moved by the garbage collector."
memory pinInMemory.
base := (PointerUtils oopForObject: memory) asInteger + 8.
least := [ :count :block |
         | best |
         best := SmallInteger maxVal.
         count timesRepeat: [
	         | started |
	         started := Time microsecondClockValue.
	         block value.
	         best := best min: Time microsecondClockValue - started ].
         best ].
{ 65536. megabyte. 8 * megabyte. 16 * megabyte } do: [ :size |
	| call whole |
	whole := memory copyFrom: from + 1 to: from + size.
	call := [ :name | [ program perform: (programClass selectorOf: name) with: to with: from with: size ] ].
	out
		nextPutAll: 'time: ';
		print: size;
		nextPutAll: ' bytes: copy ';
		print: (least value: 9 value: [ memory replaceFrom: to + 1 to: to + size with: memory startingAt: from + 1 ]);
		nextPutAll: ' us, copy by the C library ';
		print: (least value: 9 value: [
					 LibC memCopy: (ExternalAddress fromAddress: base + from) to: (ExternalAddress fromAddress: base + to) size: size ]);
		nextPutAll: ' us, exchange by three copies ';
		print: (least value: 9 value: [
					 scratch replaceFrom: 1 to: size with: memory startingAt: from + 1.
					 memory replaceFrom: from + 1 to: from + size with: memory startingAt: to + 1.
					 memory replaceFrom: to + 1 to: to + size with: scratch startingAt: 1 ]);
		nextPutAll: ' us, copy to a new ByteArray ';
		print: (least value: 9 value: [ memory copyFrom: from + 1 to: from + size ]);
		nextPutAll: ' us, copy of a whole ByteArray of that size ';
		print: (least value: 9 value: [ whole copy ]);
		nextPutAll: ' us; translated C: memcpy ';
		print: (least value: 9 value: (call value: 'copy_builtin'));
		nextPutAll: ' us, loop over words ';
		print: (least value: 3 value: (call value: 'copy_words'));
		nextPutAll: ' us, exchange loop over words ';
		print: (least value: 3 value: (call value: 'exchange_words'));
		nextPutAll: ' us';
		lf;
		flush.
	"The copy by the C library arrived where the primitive's would have."
	memory at: from + size put: 199.
	LibC memCopy: (ExternalAddress fromAddress: base + from) to: (ExternalAddress fromAddress: base + to) size: size.
	(memory at: to + size) = 199 ifFalse: [ out nextPutAll: 'the copy by the C library went wrong'; lf; flush ] ].
Smalltalk exit: 0
!
