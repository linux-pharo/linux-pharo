"
I translate the bitcode of a user program into a subclass of LPUserProgram.

A user program lives in the kernel's linear memory, at an address the kernel chooses when the program is started. So I differ from my superclass in three ways:

- the program's variables are placed from dataBase on, not from 64 KiB, and the initial memory I give the class holds that range only;
- function numbers start at 2. A program hands function pointers to the kernel as signal handlers, where 0 and 1 mean ""default"" and ""ignore"" (SIG_DFL, SIG_IGN);
- I answer how large the range of variables is (dataSize), which the kernel has to know before it can choose the address. Translating twice, first at address 0 for the size and then at the real address, is how a program is placed today: the translated methods hold absolute addresses.

	compiler := LPProgramCompiler new dataBase: 16r20000.
	programClass := compiler compile: (L2PBitcodeReader readFile: 'init.bc').
	(programClass on: kernel memory: memory stackPointer: sp) start
"
Class {
	#name : 'LPProgramCompiler',
	#superclass : 'L2PModuleCompiler',
	#instVars : [
		'dataBase',
		'dataEnd'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'measuring' }
LPProgramCompiler class >> dataSizeOf: aModule [
	"The bytes the variables of aModule need, without translating its functions."

	^ self new measure: aModule
]

{ #category : 'linking' }
LPProgramCompiler >> assignFunctionNumbers [

	(module functions reject: [ :each | each isIntrinsic ]) doWithIndex: [ :each :index |
		functionNumbers at: each put: index + 1.
		selectors at: each put: (self newSelectorFor: each) ]
]

{ #category : 'linking' }
LPProgramCompiler >> buildMemory [
	"Only the range of the program's variables; its first byte is the one at dataBase."

	| image |
	image := ByteArray new: self dataSize.
	module globals do: [ :each |
		each isDeclaration ifFalse: [ self write: each initializer at: (addresses at: each) - dataBase into: image ] ].
	^ image
]

{ #category : 'compiling' }
LPProgramCompiler >> compile: aModule [

	| programClass |
	programClass := super compile: aModule.
	programClass dataBase: dataBase.
	^ programClass
]

{ #category : 'accessing' }
LPProgramCompiler >> dataBase: anAddress [
	"Where the program's variables start. A multiple of the largest alignment they ask for;
	a page boundary always is."

	dataBase := anAddress
]

{ #category : 'accessing' }
LPProgramCompiler >> dataSize [

	^ dataEnd - dataBase
]

{ #category : 'linking' }
LPProgramCompiler >> firstDataAddress [

	^ dataBase
]

{ #category : 'linking' }
LPProgramCompiler >> functionTable [
	"Number 1 is left without a function."

	| table |
	table := Array new: functionNumbers size + 1.
	functionNumbers keysAndValuesDo: [ :function :number | table at: number put: (selectors at: function) ].
	^ table
]

{ #category : 'initialization' }
LPProgramCompiler >> initialize [

	super initialize.
	dataBase := 0.
	machineSuperclass := LPUserProgram
]

{ #category : 'linking' }
LPProgramCompiler >> layOutGlobals [

	super layOutGlobals.
	dataEnd := dataBase.
	module globals do: [ :each |
		each isDeclaration ifFalse: [ dataEnd := dataEnd max: (addresses at: each) + each valueType byteSize ] ]
]

{ #category : 'measuring' }
LPProgramCompiler >> measure: aModule [

	module := aModule.
	self layOutGlobals.
	^ self dataSize
]
