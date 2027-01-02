"
I turn executable files into classes for the kernel's loader of executables (arch/pharo/kernel/binfmt.c), which does not know what the code of a program looks like and asks.

Two kinds of file are programs to me, told apart by their first four bytes, and both must have a function _start to begin in:

- a method file of the kind whose data is placed when it is loaded (LPMF, kind 1; L2PMethodFileFormat of llvm2pharo): the program as finished methods. Loading it needs no translator, so this is the form for an image that only runs.
- LLVM bitcode, which is translated when it is first loaded. Only an image that holds the translator can do that; any other says that such a file is not a program.

The kernel loads a program in four steps, and each is one message to me:

	loader canLoad: firstBytes.                 ""is this a file for me?""
	handle := loader load: wholeFile.           ""nil when it is not a program""
	loader roomOf: handle.                      ""size and alignment of its variables""
	loader place: handle at: address in: memory.
	thread := loader threadOf: handle kernel: kernel memory: memory stackPointer: sp

A kernel that knows which program a file holds without showing me the file (programs started before, LPKernelMachine>>fn_pharo_host_exec_known:_:) sends loadAgain: with the class in place of load:. It gets the class from programOf: while the handle of an earlier loading is there.

A handle names one loading, not one file: every load: and loadAgain: answers a new one, and threadOf:kernel:memory:stackPointer: forgets it. A handle whose loading the kernel gave up before that stays; forget: drops it.

What I keep between loadings:

- programs: the class of a program, by the bytes of its file. A file is read, and translated if it is bitcode, once. The methods of the class do not depend on where the variables of a process are (LPUserProgram), so every process that runs the file is an instance of that one class, and starting a program again copies its variables and nothing else.

Several machines can share me (LPKernelMachine>>loader:). Their tasks are processes, so what reads or changes what I keep is done one process at a time.
"
Class {
	#name : 'LPProgramLoader',
	#superclass : 'Object',
	#instVars : [
		'programs',
		'loadings',
		'lastHandle',
		'refusal',
		'lock'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'loading' }
LPProgramLoader >> canLoad: someBytes [
	"Whether a file that starts with these bytes is one for load:. A method file starts with
	LPMF, LLVM bitcode with 'BC' 0xC0DE; bitcode is a program only where it can be translated."

	(self isMethodFile: someBytes) ifTrue: [ ^ true ].
	^ (self isBitcode: someBytes) and: [ self bitcodeReader notNil ]
]

{ #category : 'private' }
LPProgramLoader >> bitcodeReader [
	"The class that reads bitcode, or nil in an image without the translator. Looked up by
	name, so that this package loads into such an image without naming what is not there."

	^ Smalltalk globals at: #L2PBitcodeReader ifAbsent: [ nil ]
]

{ #category : 'loading' }
LPProgramLoader >> forget: aHandle [

	lock critical: [ loadings removeKey: aHandle ifAbsent: [  ] ]
]

{ #category : 'initialization' }
LPProgramLoader >> initialize [

	super initialize.
	programs := Dictionary new.
	loadings := Dictionary new.
	lastHandle := 0.
	lock := Semaphore forMutualExclusion
]

{ #category : 'private' }
LPProgramLoader >> isBitcode: someBytes [

	^ someBytes size >= 4 and: [ (someBytes first: 4) asByteArray = #[ 16r42 16r43 16rC0 16rDE ] ]
]

{ #category : 'private' }
LPProgramLoader >> isMethodFile: someBytes [

	^ someBytes size >= 4 and: [ (someBytes first: 4) asByteArray = L2PMethodFileFormat magic asByteArray ]
]

{ #category : 'loading' }
LPProgramLoader >> load: aByteArray [
	"Answer a new handle, above 0, for the program in aByteArray, the whole file; nil when
	it is not a program I can read. The handle's loading is the program's class and, once
	the variables are placed, the dataBase of the process."

	^ lock critical: [
		  | programClass |
		  programClass := programs at: aByteArray ifAbsent: [
			                  (self programIn: aByteArray) ifNotNil: [ :made | programs at: aByteArray copy put: made ] ].
		  programClass ifNotNil: [ self newLoadingOf: programClass ] ]
]

{ #category : 'loading' }
LPProgramLoader >> loadAgain: aProgramClass [
	"Answer a new handle for a program that I loaded before."

	^ lock critical: [ self newLoadingOf: aProgramClass ]
]

{ #category : 'private' }
LPProgramLoader >> newLoadingOf: aProgramClass [

	lastHandle := lastHandle + 1.
	loadings at: lastHandle put: aProgramClass -> nil.
	^ lastHandle
]

{ #category : 'loading' }
LPProgramLoader >> place: aHandle at: anAddress in: aMemory [
	"The kernel allocated the memory for the program's variables at anAddress, zeros.
	Write their initial contents there and answer the program's class."

	| loading |
	loading := lock critical: [ loadings at: aHandle ].
	loading value: (loading key placeDataIn: aMemory at: anAddress).
	^ loading key
]

{ #category : 'loading' }
LPProgramLoader >> programIn: aByteArray [
	"The class of the program in aByteArray, a file not seen before; nil when it is not a
	program, and refusal then says why."

	refusal := nil.
	(self isMethodFile: aByteArray) ifTrue: [ ^ self programInMethodFile: aByteArray ].
	((self isBitcode: aByteArray) and: [ self bitcodeReader notNil ]) ifTrue: [ ^ self programInBitcode: aByteArray ].
	refusal := 'neither a method file nor bitcode that this image can translate'.
	^ nil
]

{ #category : 'private' }
LPProgramLoader >> programInBitcode: aByteArray [
	"Bitcode with a _start to begin in, translated."

	| module |
	module := [ self bitcodeReader readBytes: aByteArray ]
		          on: (Smalltalk globals at: #L2PReadError)
		          do: [ :error |
			          refusal := error messageText.
			          error return: nil ].
	module ifNil: [ ^ nil ].
	(module definedFunctions anySatisfy: [ :each | each name = '_start' ]) ifFalse: [
		refusal := 'the bitcode has no function _start'.
		^ nil ].
	^ self programSuperclass translate: module
]

{ #category : 'private' }
LPProgramLoader >> programInMethodFile: aByteArray [
	"A method file whose data is placed when it is loaded, with a _start to begin in. The
	loader of method files says what is wrong with a file it does not take."

	| programClass |
	programClass := [ L2PMethodFileLoader loadBytes: aByteArray superclass: self programSuperclass ]
		                on: L2PMethodFileError
		                do: [ :error |
			                refusal := error messageText.
			                error return: nil ].
	programClass ifNil: [ ^ nil ].
	programClass canBePlaced ifFalse: [
		refusal := 'the method file is a whole program at fixed addresses (kind 0), not an executable (kind 1)'.
		^ nil ].
	(programClass selectorsByName includesKey: '_start') ifFalse: [
		refusal := 'the method file has no function _start'.
		^ nil ].
	^ programClass
]

{ #category : 'accessing' }
LPProgramLoader >> programOf: aHandle [
	"The class of the program that is loaded under aHandle."

	^ (lock critical: [ loadings at: aHandle ]) key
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

{ #category : 'accessing' }
LPProgramLoader >> refusal [
	"Why the last file that load: answered nil for is not a program; nil when there was none."

	^ refusal
]

{ #category : 'loading' }
LPProgramLoader >> roomOf: aHandle [
	"The size in bytes and the alignment of the memory the program's variables need."

	| programClass |
	programClass := self programOf: aHandle.
	^ {
		  programClass dataSize.
		  programClass dataAlignment }
]

{ #category : 'loading' }
LPProgramLoader >> threadOf: aHandle kernel: aKernel memory: aMemory stackPointer: anAddress [
	"A thread of the program that was loaded and placed under aHandle, which is forgotten:
	the kernel is about to start it."

	| loading |
	loading := lock critical: [ loadings removeKey: aHandle ].
	^ loading key
		  on: aKernel
		  memory: aMemory
		  stackPointer: anAddress
		  dataBase: loading value
]
