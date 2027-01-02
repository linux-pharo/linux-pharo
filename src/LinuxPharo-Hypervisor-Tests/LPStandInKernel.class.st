"
I stand in for a translated kernel in the tests of the hypervisor: a machine whose start_kernel is a Pharo method. It takes what is typed on the console through the same host functions a kernel uses, answers with a prompt, and ends the ways a kernel ends. So the tests need neither a kernel nor the translator.

Its commands: echo words; exit status; poweroff; crash (a panic that is not the end of the first program); spin (computes without end); hang (takes what is typed and does nothing); sleep (waits to be asked to stop, or for a signal); step (writes one, waits for a line, writes two). When the command line names a script (rdinit=), I write the line that the script writes before the command, obey the words of the command in it, and then I end with status 0.
"
Class {
	#name : 'LPStandInKernel',
	#superclass : 'LPKernelMachine',
	#instVars : [
		'unread'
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

{ #category : 'shell' }
LPStandInKernel >> endFirstProgram: aStatus [
	"What the kernel does when its first program ends."

	^ LPKernelPanic new signal: 'Attempted to kill init! exitcode=0x' , (aStatus * 256 printStringBase: 16 length: 8 padded: true) asLowercase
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
		self write: 'Booting the stand-in' , String lf.
		self write: LPGuest commandStarts , String lf.
		self obey: self scriptedCommand.
		^ self endFirstProgram: 0 ].
	[
	self write: '# '.
	self obey: (self nextLine substrings: ' ') ] repeat
]

{ #category : 'shell' }
LPStandInKernel >> nextLine [

	| line |
	[ (unread includes: Character lf) ] whileFalse: [
		| count |
		count := self fn_pharo_host_console_read: 0 _: 1000.
		count = 0
			ifTrue: [
				| flags |
				flags := self fn_pharo_host_irq_save.
				self fn_pharo_host_idle.
				self fn_pharo_host_irq_restore: flags ]
			ifFalse: [ unread := unread , (memory copyFrom: 1 to: count) asString ] ].
	line := unread copyUpTo: Character lf.
	unread := unread allButFirst: line size + 1.
	^ line
]

{ #category : 'shell' }
LPStandInKernel >> obey: words [

	words ifEmpty: [ ^ self ].
	words first = 'echo' ifTrue: [ ^ self write: (' ' join: words allButFirst) , String lf ].
	words first = 'exit' ifTrue: [ ^ self endFirstProgram: (words at: 2 ifAbsent: [ '0' ]) asInteger ].
	words first = 'poweroff' ifTrue: [ ^ self fn_pharo_host_halt: 0 ].
	words first = 'crash' ifTrue: [ ^ LPKernelPanic new signal: 'VFS: Unable to mount root fs' ].
	words first = 'spin' ifTrue: [ [ true ] whileTrue: [  ] ].
	words first = 'hang' ifTrue: [ [ true ] whileTrue: [ self nextLine ] ].
	words first = 'sleep' ifTrue: [
		[
		| line parts |
		line := self nextLine.
		line = 'linux-pharo-stop' ifTrue: [ ^ self endFirstProgram: 143 ].
		parts := line substrings: ' '.
		(parts size >= 2 and: [ parts first = 'linux-pharo-signal' ]) ifTrue: [
			^ self endFirstProgram: 128 + parts second asInteger ] ] repeat ].
	words first = 'step' ifTrue: [
		self write: 'one' , String lf.
		self nextLine.
		^ self write: 'two' , String lf ].
	self write: words first , ': not found' , String lf
]

{ #category : 'shell' }
LPStandInKernel >> scriptedCommand [
	"The words of the command in the script of the initrd, quoted there as sh takes them."

	| line stream words |
	line := self initrd asString lines detect: [ :each | each endsWith: '</dev/null' ].
	stream := (line allButFirst: (line findString: '"$@"'' ') + 5) readStream.
	words := OrderedCollection new.
	[ stream peek = $' ] whileTrue: [
		| word |
		stream next.
		word := WriteStream on: String new.
		[
		word nextPutAll: (stream upTo: $').
		stream peek = $\ ] whileTrue: [
			stream next.
			word nextPut: stream next.
			stream next ].
		words add: word contents.
		stream peek = Character space ifTrue: [ stream next ] ].
	^ words
]

{ #category : 'shell' }
LPStandInKernel >> write: aString [

	self output
		nextPutAll: aString;
		flush
]
