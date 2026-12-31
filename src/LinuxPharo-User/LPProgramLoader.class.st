"
I turn executable files into classes for the kernel's loader of executables (arch/pharo/kernel/binfmt.c), which does not know what the code of a program looks like and asks.

A file I can load is LLVM bitcode with a function _start. The kernel loads a program in four steps, and each is one message to me:

	loader canLoad: firstBytes.                 ""is this a file for me?""
	handle := loader load: wholeFile.           ""nil when it is not a program""
	loader roomOf: handle.                      ""size and alignment of its variables""
	loader place: handle at: address in: memory.
	thread := loader threadOf: handle kernel: kernel memory: memory stackPointer: sp

A handle names one loading, not one file: every load: answers a new one, and threadOf:kernel:memory:stackPointer: forgets it. A handle whose loading the kernel gave up before that stays; forget: drops it.

What I keep between loadings:

- programs: the class of a program, by the bytes of its file. A file is read and translated once. The methods of the class do not depend on where the variables of a process are (LPUserProgram), so every process that runs the file is an instance of that one class, and starting a program again copies its variables and nothing else.
"
Class {
	#name : 'LPProgramLoader',
	#superclass : 'Object',
	#instVars : [
		'programs',
		'loadings',
		'lastHandle'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'loading' }
LPProgramLoader >> canLoad: someBytes [
	"Whether a file that starts with these bytes is one for load:. LLVM bitcode starts with
	'BC' 0xC0DE."

	^ someBytes size >= 4 and: [ (someBytes first: 4) asByteArray = #[ 16r42 16r43 16rC0 16rDE ] ]
]

{ #category : 'loading' }
LPProgramLoader >> forget: aHandle [

	loadings removeKey: aHandle ifAbsent: [  ]
]

{ #category : 'initialization' }
LPProgramLoader >> initialize [

	super initialize.
	programs := Dictionary new.
	loadings := Dictionary new.
	lastHandle := 0
]

{ #category : 'loading' }
LPProgramLoader >> load: aByteArray [
	"Answer a new handle, above 0, for the program in aByteArray, the whole file; nil when
	it is not a program I can read. The handle's loading is the program's class and, once
	the variables are placed, the dataBase of the process."

	| programClass |
	programClass := programs at: aByteArray ifAbsent: [
		                (self programIn: aByteArray)
			                ifNil: [ ^ nil ]
			                ifNotNil: [ :made | programs at: aByteArray copy put: made ] ].
	lastHandle := lastHandle + 1.
	loadings at: lastHandle put: programClass -> nil.
	^ lastHandle
]

{ #category : 'loading' }
LPProgramLoader >> place: aHandle at: anAddress in: aMemory [
	"The kernel allocated the memory for the program's variables at anAddress, zeros.
	Write their initial contents there and answer the program's class."

	| loading |
	loading := loadings at: aHandle.
	loading value: (loading key placeDataIn: aMemory at: anAddress).
	^ loading key
]

{ #category : 'loading' }
LPProgramLoader >> programIn: aByteArray [
	"The class of the program in aByteArray, a file not seen before: bitcode with a _start
	to begin in, translated. nil when it is not that."

	| module |
	module := [ L2PBitcodeReader readBytes: aByteArray ]
		          on: L2PReadError
		          do: [ :error | error return: nil ].
	(module notNil and: [ module definedFunctions anySatisfy: [ :each | each name = '_start' ] ]) ifFalse: [ ^ nil ].
	^ self programSuperclass translate: module
]

{ #category : 'accessing' }
LPProgramLoader >> programSuperclass [

	^ LPUserProgram
]

{ #category : 'accessing' }
LPProgramLoader >> programs [
	"The classes of the programs loaded so far."

	^ programs values
]

{ #category : 'loading' }
LPProgramLoader >> roomOf: aHandle [
	"The size in bytes and the alignment of the memory the program's variables need."

	| programClass |
	programClass := (loadings at: aHandle) key.
	^ {
		  programClass dataSize.
		  programClass dataAlignment }
]

{ #category : 'loading' }
LPProgramLoader >> threadOf: aHandle kernel: aKernel memory: aMemory stackPointer: anAddress [
	"A thread of the program that was loaded and placed under aHandle, which is forgotten:
	the kernel is about to start it."

	| loading |
	loading := loadings removeKey: aHandle.
	^ loading key
		  on: aKernel
		  memory: aMemory
		  stackPointer: anAddress
		  dataBase: loading value
]
