"
I turn executable files into classes for the kernel's loader of executables (arch/pharo/kernel/binfmt.c), which does not know what the code of a program looks like and asks.

A file I can load is LLVM bitcode with a function _start. The kernel loads a program in four steps, and each is one message to me:

	loader canLoad: firstBytes.                 ""is this a file for me?""
	handle := loader load: wholeFile.           ""nil when it is not a program""
	loader roomOf: handle.                      ""size and alignment of its variables""
	loader place: handle at: address in: memory.
	programClass := loader enter: handle        ""the class to make the thread of""

A handle names one loading, not one file: every load: answers a new one, and enter: forgets it. A handle whose loading the kernel gave up before enter: stays; forget: drops it.

What I keep between loadings:

- modules: the bitcode read into a module, by the bytes of the file. The same file is read once.
- classes: per module, the class translated for each address its variables were placed at. Translated methods hold absolute addresses, so a class serves only that address; a program started again where it was before is not translated again.
"
Class {
	#name : 'LPProgramLoader',
	#superclass : 'Object',
	#instVars : [
		'modules',
		'classes',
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
LPProgramLoader >> enter: aHandle [
	"The class of the program that was loaded and placed under aHandle, which is forgotten:
	the kernel is about to start it."

	^ (loadings removeKey: aHandle) value
]

{ #category : 'loading' }
LPProgramLoader >> forget: aHandle [

	loadings removeKey: aHandle ifAbsent: [  ]
]

{ #category : 'initialization' }
LPProgramLoader >> initialize [

	super initialize.
	modules := Dictionary new.
	classes := IdentityDictionary new.
	loadings := Dictionary new.
	lastHandle := 0
]

{ #category : 'loading' }
LPProgramLoader >> load: aByteArray [
	"Answer a new handle, above 0, for the program in aByteArray, the whole file; nil when
	it is not bitcode that can be read, or has no _start to begin in."

	| module |
	module := modules at: aByteArray ifAbsent: [
		          | read |
		          read := [ L2PBitcodeReader readBytes: aByteArray ]
			                  on: L2PReadError
			                  do: [ :error | error return: nil ].
		          (read notNil and: [ read definedFunctions anySatisfy: [ :each | each name = '_start' ] ])
			          ifFalse: [ ^ nil ].
		          modules at: aByteArray copy put: read ].
	lastHandle := lastHandle + 1.
	loadings at: lastHandle put: module -> nil.
	^ lastHandle
]

{ #category : 'loading' }
LPProgramLoader >> place: aHandle at: anAddress in: aMemory [
	"The kernel allocated the memory for the program's variables at anAddress. Find or make
	the class for that address, write the variables' initial contents and answer the class."

	| loading programClass |
	loading := loadings at: aHandle.
	programClass := (classes at: loading key ifAbsentPut: [ Dictionary new ])
		                at: anAddress
		                ifAbsentPut: [ self programSuperclass translate: loading key at: anAddress ].
	programClass placeIn: aMemory.
	loading value: programClass.
	^ programClass
]

{ #category : 'accessing' }
LPProgramLoader >> programSuperclass [

	^ LPUserProgram
]

{ #category : 'loading' }
LPProgramLoader >> roomOf: aHandle [
	"The size in bytes and the alignment of the memory the program's variables need."

	^ self programSuperclass roomFor: (loadings at: aHandle) key
]
