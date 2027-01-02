"
I check what the loader of user programs does in an image that only runs: one without the translator, where the classes that read and translate bitcode do not exist. The image I run in has them, so one test takes them from the loader and another looks for their names in the compiled methods: a method that names a class which is not there is loaded all the same, and stops the kernel only when a program is started.
"
Class {
	#name : 'LPProgramLoaderTest',
	#superclass : 'TestCase',
	#category : 'LinuxPharo-User-Tests',
	#package : 'LinuxPharo-User-Tests'
}

{ #category : 'helpers' }
LPProgramLoaderTest >> loaderWithoutTranslator [

	| loaderClass |
	loaderClass := LPProgramLoader newAnonymousSubclass.
	loaderClass compile: 'bitcodeReader
	^ nil'.
	^ loaderClass new
]

{ #category : 'tests' }
LPProgramLoaderTest >> testAStartedFileIsKnownByItsNumbers [
	"The kernel need not show a file again whose program I remember, and a file with any other
	number is not known. Each loading has a handle of its own."

	| machine memory loader program first second |
	program := LPUserProgram newAnonymousSubclass.
	program class compile: 'dataSize ^ 4660'.
	program class compile: 'dataAlignment ^ 16'.
	loader := LPProgramLoader new.
	memory := ByteArray new: 256.
	machine := LPKernelMachine basicNew.
	machine loader: loader.
	machine instVarNamed: 'memory' put: memory.
	1 to: 32 do: [ :index | memory at: 64 + index put: index ].
	self assert: (machine fn_pharo_host_exec_known: 64 _: 128) equals: 0.
	first := loader loadAgain: program.
	machine fn_pharo_host_exec_remember: first _: 64.
	second := machine fn_pharo_host_exec_known: 64 _: 128.
	self assert: second > 0.
	self deny: second equals: first.
	self assert: (loader programOf: second) identicalTo: program.
	self assert: (memory uint32AtOffset: 128) equals: 4660.
	self assert: (memory uint32AtOffset: 132) equals: 16.
	1 to: 32 do: [ :index |
		memory at: 64 + index put: index + 100.
		self assert: (machine fn_pharo_host_exec_known: 64 _: 128) equals: 0.
		memory at: 64 + index put: index ].
	self assert: (machine fn_pharo_host_exec_known: 64 _: 128) > 0
]

{ #category : 'tests' }
LPProgramLoaderTest >> testBitcodeIsNotAProgramWithoutTheTranslator [
	"The kernel then goes on to its next format, and execve fails with ENOEXEC."

	| loader bitcode |
	loader := self loaderWithoutTranslator.
	bitcode := #[ 16r42 16r43 16rC0 16rDE 0 0 0 0 ].
	self deny: (loader canLoad: bitcode).
	self assert: (loader load: bitcode) isNil.
	self assert: loader refusal notNil
]

{ #category : 'tests' }
LPProgramLoaderTest >> testDamagedFilesAreRefused [
	"Files that start like a program and are none: an answer, not an error."

	| loader |
	loader := LPProgramLoader new.
	{ #[ 16r42 16r43 16rC0 16rDE 0 0 0 0 ]. 'LPMF and nothing of a method file' asByteArray } do: [ :bytes |
		self assert: (loader canLoad: bytes).
		self assert: (loader load: bytes) isNil.
		self assert: loader refusal notNil ]
]

{ #category : 'tests' }
LPProgramLoaderTest >> testNothingNamesAClassOfTheTranslator [
	"An image that only runs holds two packages of llvm2pharo, the runtime and the loader of
	method files. What is ours and is loaded there may name no other."

	| found |
	found := OrderedCollection new.
	#( 'LinuxPharo-Machine' 'LinuxPharo-Kernel' 'LinuxPharo-User' ) do: [ :name |
		(PackageOrganizer default packageNamed: name) methods do: [ :method |
			method allLiterals do: [ :literal |
				((literal isKindOf: LiteralVariable) and: [
					 literal value isClass and: [
						 (literal value package name beginsWith: 'LLVM2Pharo') and: [
							 (#( 'LLVM2Pharo-Runtime' 'LLVM2Pharo-Loader' ) includes: literal value package name) not ] ] ])
					ifTrue: [ found add: method printString , ' names ' , literal value name ] ] ] ].
	self assertEmpty: found
]
