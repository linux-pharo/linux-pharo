"Translate the kernel named by LINUX_PHARO_BITCODE, boot it to the shell of busybox in the
initial RAM file system named by LINUX_PHARO_INITRD, and type commands. For each: the CPU
time of the thread that runs the image, and the time that passed. With COUNT=1 also how the
calls of memcpy, memset and memmove that reach the machine are distributed over lengths; the
counting takes time of its own. See run.sh.

A program that is started where it did not run before is translated first, which takes
seconds and hides everything else; which commands that hits depends on where the kernel
finds memory. So that time is measured and said, and left out of the last figure of each
line; and since new methods also start cold, each command gets six turns. Compare the least."
| out note environment compiler machine console cpu step wait counts limits report translating source |
out := Stdio stdout.
environment := OSEnvironment current.
note := [ :text | out nextPutAll: text; lf; flush ].
cpu := [ | fields |
	fields := ('/proc/thread-self/stat' asFileReference readStreamDo: [ :s | s contents ]) substrings.
	((fields at: 14) asInteger + (fields at: 15) asInteger) * 10 ].
compiler := L2PModuleCompiler new.
compiler
	memorySize: 64 * 1024 * 1024;
	layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
	machineSuperclass: LPKernelMachine;
	stubUnsupported: true.
machine := (compiler compile: (L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE'))) new.
limits := #( 0 1 2 4 8 12 16 32 64 256 1024 4096 ).
counts := Dictionary new.
Smalltalk at: #LPBlockCounts put: counts.
Smalltalk at: #LPBlockLimits put: limits.
(environment at: 'COUNT' ifAbsent: [ '0' ]) = '1' ifTrue: [
	#( memcpy memset memsetNotZero memmove ) do: [ :name | counts at: name put: { Array new: limits size + 1 withAll: 0. 0 } ].
	#( memcpy memset memmove ) do: [ :name | | source |
		source := (L2PMachine >> ('fn_' , name , ':_:_:') asSymbol) sourceCode.
		L2PMachine compile: (source copyReplaceAll: 'fn_' , name with: 'plain_' , name) classified: 'counting'.
		L2PMachine compile: 'fn_' , name , ': a _: b _: n
	| entry slot |
	entry := (Smalltalk at: #LPBlockCounts) at: #' , name
			, (name = #memset ifTrue: [ '. (b bitAnd: 255) = 0 ifFalse: [ entry := (Smalltalk at: #LPBlockCounts) at: #memsetNotZero ]' ] ifFalse: [ '' ]) , '.
	slot := (Smalltalk at: #LPBlockLimits) findFirst: [ :each | n <= each ].
	slot = 0 ifTrue: [ slot := entry first size ].
	entry first at: slot put: (entry first at: slot) + 1.
	entry at: 2 put: (entry at: 2) + n.
	^ self plain_' , name , ': a _: b _: n' classified: 'counting' ] ].
report := [ :title |
	counts keysAndValuesDo: [ :name :entry |
		note value: title , ', ' , name , ': ' , entry second printString , ' bytes; calls with at most '
			, (' ' join: ((1 to: limits size) collect: [ :i | (limits at: i) printString , ':' , (entry first at: i) printString ]))
			, ' more:' , entry first last printString.
		entry at: 1 put: (Array new: limits size + 1 withAll: 0); at: 2 put: 0 ] ].
translating := { 0. 0 }.
Smalltalk at: #LPTranslating put: translating.
source := (LPUserProgram class >> #translate:at:) sourceCode.
LPUserProgram class compile: (source copyReplaceAll: 'translate: aModule at:' with: 'plainTranslate: aModule at:') classified: 'timing'.
LPUserProgram class compile: 'translate: aModule at: anAddress
	| started result totals |
	started := Time microsecondClockValue.
	result := self plainTranslate: aModule at: anAddress.
	totals := Smalltalk at: #LPTranslating.
	totals at: 1 put: (totals at: 1) + 1; at: 2 put: (totals at: 2) + Time microsecondClockValue - started.
	^ result' classified: 'timing'.
console := WriteStream on: String new.
machine commandLine: 'console=pharo rdinit=/bin/sh'.
machine initrd: ((environment at: 'LINUX_PHARO_INITRD') asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ]).
machine output: console.
wait := [ :from | | deadline |
	deadline := Time millisecondClockValue + 600000.
	[ console position > from and: [ (console contents allButFirst: from) endsWith: '/ # ' ] ] whileFalse: [
		Time millisecondClockValue > deadline ifTrue: [ note value: 'no prompt; the console:'. note value: console contents. Smalltalk exit: 1 ].
		(Delay forMilliseconds: 2) wait ] ].
step := [ :title :line | | from c0 t0 wall |
	translating at: 1 put: 0; at: 2 put: 0.
	from := console position + line size. c0 := cpu value. t0 := Time microsecondClockValue.
	machine type: line asByteArray , #[ 10 ].
	wait value: from.
	wall := Time microsecondClockValue - t0.
	note value: title , ': CPU ' , (cpu value - c0) printString , ' ms, wall ' , (wall // 1000) printString , ' ms, '
		, translating first printString , ' translated in ' , (translating second // 1000) printString , ' ms, the rest '
		, (wall - translating second // 1000) printString , ' ms'.
	report value: title ].
[ | c0 t0 |
c0 := cpu value. t0 := Time microsecondClockValue.
[ machine boot ] forkAt: Processor userBackgroundPriority.
wait value: 0.
note value: 'boot to the prompt: CPU ' , (cpu value - c0) printString , ' ms, wall ' , ((Time microsecondClockValue - t0) // 1000) printString , ' ms'.
report value: 'boot'.
1 to: 6 do: [ :turn | | n |
	n := ', turn ' , turn printString.
	step value: 'ls /' , n value: 'ls /'.
	step value: '10,000 turns of a shell loop' , n value: 'for a in 0 1 2 3 4 5 6 7 8 9; do for b in 0 1 2 3 4 5 6 7 8 9; do for c in 0 1 2 3 4 5 6 7 8 9; do for d in 0 1 2 3 4 5 6 7 8 9; do :; done; done; done; done'.
	step value: 'write 4 x busybox' , n value: 'cat /bin/busybox /bin/busybox /bin/busybox /bin/busybox > /tmp4'.
	step value: 'copy it twice into one file' , n value: 'cat /tmp4 /tmp4 > /tmp8'.
	step value: 'read that file' , n value: 'cat /tmp8 > /dev/null'.
	step value: 'read it ten times' , n value: 'for i in 0 1 2 3 4 5 6 7 8 9; do cat /tmp8 > /dev/null; done'.
	step value: 'start a program ten times' , n value: 'for i in 0 1 2 3 4 5 6 7 8 9; do /bin/true; done' ].
step value: 'sizes' value: 'ls -l /bin/busybox /tmp4 /tmp8'.
note value: (console contents last: 300).
Smalltalk exit: 0 ] forkAt: 70.
Processor activeProcess suspend
!
