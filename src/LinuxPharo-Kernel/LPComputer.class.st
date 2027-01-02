"
I am a computer: the parts that are there before the kernel starts and after it has stopped. I put them into a machine, an LPKernelMachine, start it, and start another one with the same parts when the kernel asks for a restart.

	LPComputer new
		kernel: aTranslatedKernel;
		commandLine: 'console=pharo root=/dev/pda';
		addDisk: (LPDisk onFile: 'disk.img');
		powerOn

A machine is one life of the kernel: memory, tasks, interrupts. Nothing of it is left after a restart, as on a real computer. What the kernel finds again is what it wrote to a disk.

powerOn answers when the kernel has switched the computer off: what it halted with, or nil when start_kernel returned. An error in the kernel goes to the sender, and machine is then the one it happened in.

- kernel: the class of the translated kernel, a subclass of LPKernelMachine.
- commandLine, initrd, output, input, networkDevice: as in LPKernelMachine.
- typed: bytes that were typed before the computer was switched on. The first kernel gets them.
- disks: the LPDisks, the kernel's pda, pdb and so on.
- preparations: blocks that get each machine before it starts, for parts that I do not know.
- machine: the running one, or the last.
"
Class {
	#name : 'LPComputer',
	#superclass : 'Object',
	#instVars : [
		'kernel',
		'commandLine',
		'initrd',
		'output',
		'input',
		'typed',
		'networkDevice',
		'disks',
		'preparations',
		'machine'
	],
	#category : 'LinuxPharo-Kernel',
	#package : 'LinuxPharo-Kernel'
}

{ #category : 'parts' }
LPComputer >> addDisk: aDisk [

	disks addLast: aDisk
]

{ #category : 'running' }
LPComputer >> assemble [
	"A machine with all parts in it, which has not started."

	| new |
	new := kernel new.
	new commandLine: commandLine.
	initrd ifNotNil: [ new initrd: initrd ].
	output ifNotNil: [ new output: output ].
	input ifNotNil: [ new input: input ].
	networkDevice ifNotNil: [ new networkDevice: networkDevice ].
	disks do: [ :each | new addDisk: each ].
	preparations do: [ :each | each value: new ].
	^ new
]

{ #category : 'parts' }
LPComputer >> beforeStart: aBlock [
	"aBlock gets each machine before its kernel starts."

	preparations addLast: aBlock
]

{ #category : 'parts' }
LPComputer >> commandLine: aString [

	commandLine := aString
]

{ #category : 'parts' }
LPComputer >> disks [

	^ disks
]

{ #category : 'initialization' }
LPComputer >> initialize [

	super initialize.
	commandLine := ''.
	typed := ByteArray new.
	disks := OrderedCollection new.
	preparations := OrderedCollection new
]

{ #category : 'parts' }
LPComputer >> initrd: aByteArray [

	initrd := aByteArray
]

{ #category : 'parts' }
LPComputer >> input: aStream [

	input := aStream
]

{ #category : 'parts' }
LPComputer >> kernel: aClass [

	kernel := aClass
]

{ #category : 'running' }
LPComputer >> machine [

	^ machine
]

{ #category : 'parts' }
LPComputer >> networkDevice: aDevice [

	networkDevice := aDevice
]

{ #category : 'parts' }
LPComputer >> output: aStream [

	output := aStream
]

{ #category : 'running' }
LPComputer >> powerOn [

	| code |
	[
	"The memory of the last machine can go before the next one takes its own."
	machine := nil.
	machine := self assemble.
	machine type: typed.
	typed := ByteArray new.
	code := machine boot.
	code = self restartCode ] whileTrue.
	^ code
]

{ #category : 'running' }
LPComputer >> powerOnWithNotesTo: aBlock [
	"Switch on, tell aBlock how it ended, in lines of text, and answer an exit status: 0 when
	the kernel stopped by itself, 1 when it stopped with an error, whose C functions are then
	named, innermost first, and then the innermost methods of the image with their arguments."

	| code |
	code := [ self powerOn ]
		        on: Error
		        do: [ :error |
			        machine output lf.
			        aBlock value: 'stopped: ' , error description.
			        (machine cStackFrom: error signalerContext) do: [ :name | aBlock value: '  in ' , name ].
			        (error signalerContext stackOfSize: 12) do: [ :each |
				        aBlock value: '  at ' , each printString , (String streamContents: [ :stream |
						         each arguments do: [ :argument |
							         stream space; nextPutAll: (argument printStringLimitedTo: 40) ] ]) ].
			        ^ 1 ].
	aBlock value: (code
			 ifNil: [ 'start_kernel returned' ]
			 ifNotNil: [ 'the kernel halted with ' , code printString ]).
	^ 0
]

{ #category : 'running' }
LPComputer >> restartCode [
	"What machine_restart() of arch/pharo/kernel/reboot.c halts with"

	^ 1
]

{ #category : 'parts' }
LPComputer >> type: someBytes [

	typed := typed , someBytes asByteArray
]
