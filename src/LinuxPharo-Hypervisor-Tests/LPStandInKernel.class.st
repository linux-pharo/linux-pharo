"
I stand in for a translated kernel in the tests of the hypervisor: a machine whose start_kernel is a Pharo method. It takes what is typed on the console through the same host functions a kernel uses, answers with a prompt, and ends the ways a kernel ends. So the tests need neither a kernel nor the translator.

Its commands: echo words; exit status; poweroff; crash (a panic that is not the end of the first program); spin (computes without end); hang (takes what is typed and does nothing); sleep (waits to be asked to stop, or for a signal); step (writes one, waits for a line, writes two).

When the command line names the agent (rdinit=), I stand in for the agent too: I send and obey the frames of LPAgentLink. Every program that I am asked to run obeys the words of its command at once. Besides those above they can be: fail words (written to the standard error); cat (writes what it reads, and ends with its input); size (writes the size of its terminal and ends when that changes); env; missing (cannot be started). The first is the command, with which I end.
"
Class {
	#name : 'LPStandInKernel',
	#superclass : 'LPKernelMachine',
	#instVars : [
		'unread',
		'programs',
		'program'
	],
	#category : 'LinuxPharo-Hypervisor-Tests',
	#package : 'LinuxPharo-Hypervisor-Tests'
}

{ #category : 'instance creation' }
LPStandInKernel class >> newMemory [

	^ ByteArray new: 4096
]

{ #category : 'calling' }
LPStandInKernel >> call: aFunctionName withArguments: anArray [

	^ self perform: ('fn_' , aFunctionName) asSymbol
]

{ #category : 'host' }
LPStandInKernel >> fn_pharo_do_irq: anInterrupt [

	^ 0
]

{ #category : 'shell' }
LPStandInKernel >> fn_start_kernel [

	unread := ''.
	self fn_pharo_host_irq_restore: 1.
	(self commandLine includesSubstring: 'rdinit=') ifTrue: [
		self output nextPutAll: 'Booting the stand-in' , String lf.
		(self initrd asString includesSubstring: 'the agent') ifFalse: [ LPKernelPanic new signal: 'No working init found.' ].
		^ self serve ].
	[
	self write: '# '.
	self obey: (self nextLine substrings: ' ') ] repeat
]

{ #category : 'shell' }
LPStandInKernel >> obey: words [

	words ifEmpty: [ ^ self ].
	program ifNotNil: [ (self obeyAsProgram: words) ifTrue: [ ^ self ] ].
	words first = 'echo' ifTrue: [ ^ self write: (' ' join: words allButFirst) , String lf ].
	words first = 'exit' ifTrue: [ ^ self endFirstProgram: (words at: 2 ifAbsent: [ '0' ]) asInteger ].
	words first = 'poweroff' ifTrue: [ ^ self fn_pharo_host_halt: 0 ].
	words first = 'crash' ifTrue: [ ^ LPKernelPanic new signal: 'VFS: Unable to mount root fs' ].
	words first = 'spin' ifTrue: [ [ true ] whileTrue: [  ] ].
	words first = 'hang' ifTrue: [ [ true ] whileTrue: [ self nextLine ] ].
	self write: words first , ': not found' , String lf
]

{ #category : 'shell' }
LPStandInKernel >> endFirstProgram: aStatus [
	"What the kernel does when its first program ends."

	^ LPKernelPanic new signal: 'Attempted to kill init! exitcode=0x' , (aStatus * 256 printStringBase: 16 length: 8 padded: true) asLowercase
]

{ #category : 'agent' }
LPStandInKernel >> endProgram: aStatus [

	| number |
	number := program.
	programs removeKey: number.
	program := nil.
	self send: $X for: number contents: (ByteArray with: aStatus).
	number = 1 ifTrue: [ self endFirstProgram: aStatus ]
]

{ #category : 'shell' }
LPStandInKernel >> nextLine [

	| line |
	[ unread includes: Character lf ] whileFalse: [ self readMore ].
	line := unread copyUpTo: Character lf.
	unread := unread allButFirst: line size + 1.
	^ line
]

{ #category : 'agent' }
LPStandInKernel >> obeyAsProgram: words [
	"Whether these are words that only a program of the agent knows. Those that wait for
	something stay in programs, and hear: gets it."

	words first = 'exit' ifTrue: [
		self endProgram: (words at: 2 ifAbsent: [ '0' ]) asInteger.
		^ true ].
	(#( 'sleep' 'cat' 'size' ) includes: words first) ifTrue: [ ^ true ].
	words first = 'step' ifTrue: [
		self write: 'one' , String lf.
		^ true ].
	words first = 'fail' ifTrue: [
		self send: $E for: program contents: ((' ' join: words allButFirst) , String lf) asByteArray.
		^ true ].
	^ false
]

{ #category : 'agent' }
LPStandInKernel >> program: aNumber hears: aCharacter contents: someBytes [
	"What one of the programs that wait for something does."

	| word |
	programs at: aNumber ifAbsent: [ ^ self ].
	program := aNumber.
	word := programs at: aNumber.
	aCharacter = $K ifTrue: [ ^ self endProgram: 128 + someBytes first ].
	(aCharacter = $W and: [ word = 'size' ]) ifTrue: [
		self write: (someBytes unsignedShortAt: 1 bigEndian: false) printString , ' ' , (someBytes unsignedShortAt: 3 bigEndian: false) printString , String lf.
		^ self endProgram: 0 ].
	aCharacter = $I ifTrue: [
		self send: $A for: program contents: ((ByteArray new: 4) unsignedLongAt: 1 put: someBytes size bigEndian: false; yourself).
		word = 'cat' ifTrue: [ someBytes isEmpty ifTrue: [ ^ self endProgram: 0 ] ifFalse: [ self write: someBytes asString ] ].
		word = 'step' ifTrue: [
			self write: 'two' , String lf.
			^ self endProgram: 0 ] ].
	program := nil
]

{ #category : 'agent' }
LPStandInKernel >> readFrame [
	"The character, the number and the contents of the next frame that is typed."

	| bytes size contents |
	[ unread size >= 8 ] whileFalse: [ self readMore ].
	bytes := (unread first: 8) asByteArray.
	bytes first = 255 ifFalse: [ self error: 'not a frame' ].
	size := bytes unsignedLongAt: 5 bigEndian: false.
	[ unread size >= (8 + size) ] whileFalse: [ self readMore ].
	contents := (unread copyFrom: 9 to: 8 + size) asByteArray.
	unread := unread allButFirst: 8 + size.
	^ { bytes second asCharacter. bytes unsignedShortAt: 3 bigEndian: false. contents }
]

{ #category : 'shell' }
LPStandInKernel >> readMore [
	"Wait until something is typed."

	| count flags |
	count := self fn_pharo_host_console_read: 0 _: 1000.
	count > 0 ifTrue: [ ^ unread := unread , (memory copyFrom: 1 to: count) asString ].
	flags := self fn_pharo_host_irq_save.
	self fn_pharo_host_idle.
	self fn_pharo_host_irq_restore: flags
]

{ #category : 'agent' }
LPStandInKernel >> run: someBytes as: aNumber [

	| words count |
	words := ((someBytes allButFirst: 8) asString allButLast splitOn: (Character value: 0)) asArray.
	count := someBytes unsignedShortAt: 7 bigEndian: false.
	words second = 'missing' ifTrue: [
		self send: $F for: aNumber contents: ({ $x asInteger. 2 } as: ByteArray).
		aNumber = 1 ifTrue: [ self endFirstProgram: 127 ].
		^ self ].
	programs at: aNumber put: words second.
	program := aNumber.
	words second = 'env'
		ifTrue: [ (words allButFirst: count + 1) do: [ :each | self write: each , String lf ] ]
		ifFalse: [ self obey: (words copyFrom: 2 to: count + 1) ].
	"One that waits goes on when something comes for it."
	(program isNil or: [ #( 'sleep' 'cat' 'size' 'step' ) includes: words second ])
		ifTrue: [ program := nil ]
		ifFalse: [ self endProgram: 0 ]
]

{ #category : 'agent' }
LPStandInKernel >> send: aCharacter for: aNumber contents: someBytes [

	self output
		nextPutAll: (LPAgentLink frame: aCharacter number: aNumber contents: someBytes) asString;
		flush
]

{ #category : 'agent' }
LPStandInKernel >> serve [

	programs := Dictionary new.
	self send: $H for: 0 contents: #[  ].
	[
	| frame |
	frame := self readFrame.
	frame first = $R
		ifTrue: [ self run: frame third as: frame second ]
		ifFalse: [ self program: frame second hears: frame first contents: frame third ] ] repeat
]

{ #category : 'shell' }
LPStandInKernel >> write: aString [

	program ifNotNil: [ ^ self send: $O for: program contents: aString asByteArray ].
	self output
		nextPutAll: aString;
		flush
]
