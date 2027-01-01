"
I look every few milliseconds at what a running machine does, from a process above it, and count: the innermost C function, and every C function that is open. Compare two of my reports, one of the slow case and one of a fast one: the difference says more than either.

	sampler := LPKernelSampler on: machine.
	sampler start. ... sampler stop.
	sampler reportOn: Stdio stdout.

The VM changes processes only where a method is called or a loop goes back, so a long primitive is counted for what runs after it. The report also says how often the VM threw old machine code away meanwhile to make room, and how many samples found machine code and not the interpreter. Where the interpreter was found in C functions, they are listed with the number of literals and the bytes of their methods: the JIT refuses a method that has too many of either.
"
Class {
	#name : 'LPKernelSampler',
	#superclass : 'Object',
	#instVars : [
		'machine',
		'process',
		'samples',
		'compiled',
		'interpreted',
		'innermost',
		'open',
		'compactionsBefore',
		'compactions'
	],
	#category : 'LinuxPharo-Debugging',
	#package : 'LinuxPharo-Debugging'
}

{ #category : 'instance creation' }
LPKernelSampler class >> on: aMachine [

	^ self new setMachine: aMachine
]

{ #category : 'accessing' }
LPKernelSampler >> compactions [
	"How often the VM made room for machine code between start and stop."

	^ compactions
]

{ #category : 'accessing' }
LPKernelSampler >> innermost [
	"A bag of the innermost C functions."

	^ innermost
]

{ #category : 'accessing' }
LPKernelSampler >> interpreted [
	"A bag of the innermost C functions that the interpreter ran."

	^ interpreted
]

{ #category : 'accessing' }
LPKernelSampler >> open [
	"A bag of the C functions that were open, each at most once for a sample."

	^ open
]

{ #category : 'reporting' }
LPKernelSampler >> reportOn: aStream [

	aStream
		print: samples;
		nextPutAll: ' samples, ';
		print: compiled * 100 // (samples max: 1);
		nextPutAll: '% in machine code; the VM made room for machine code ';
		print: compactions;
		nextPutAll: ' times';
		lf.
	{
		('innermost' -> innermost).
		('innermost, in the interpreter' -> interpreted).
		('open' -> open) } do: [ :each |
		| sorted |
		aStream nextPutAll: each key; lf.
		sorted := each value sortedCounts.
		(sorted first: (40 min: sorted size)) do: [ :pair |
			aStream
				nextPutAll: '  ';
				print: (pair key * 1000 / samples) rounded / 10.0;
				nextPutAll: '% ';
				nextPutAll: pair value;
				lf ] ]
]

{ #category : 'private' }
LPKernelSampler >> sample [

	| task context names |
	samples := samples + 1.
	task := machine instVarNamed: 'current'.
	context := task ifNotNil: [ task process ifNotNil: [ :taskProcess | taskProcess suspendedContext ] ].
	context ifNil: [ ^ innermost add: '(no task)' ].
	(context xray bitAnd: 12) ~= 0
		ifTrue: [ compiled := compiled + 1 ]
		ifFalse: [ self sampleInterpreted: context ].
	names := OrderedCollection new.
	[ context isNil ] whileFalse: [
		| selector |
		selector := context selector ifNil: [ '' ].
		(selector beginsWith: 'fn_') ifTrue: [
			names add: (context receiver == machine ifTrue: [ '' ] ifFalse: [ 'program: ' ])
				, ((selector allButFirst: 3) copyUpTo: $:) ].
		context := context sender ].
	innermost add: (names ifEmpty: [ '(no C function)' ] ifNotEmpty: [ names first ]).
	open addAll: names asSet
]

{ #category : 'private' }
LPKernelSampler >> sampleInterpreted: aContext [

	| selector method |
	selector := aContext selector ifNil: [ '' ].
	(selector beginsWith: 'fn_') ifFalse: [ ^ self ].
	method := aContext method.
	interpreted add: ((selector allButFirst: 3) copyUpTo: $:)
		, ' (' , method numLiterals printString , ' literals, '
		, (method endPC - method initialPC + 1) printString , ' bytes)'
]

{ #category : 'accessing' }
LPKernelSampler >> samples [

	^ samples
]

{ #category : 'initialization' }
LPKernelSampler >> setMachine: aMachine [

	machine := aMachine
]

{ #category : 'sampling' }
LPKernelSampler >> start [

	samples := compiled := 0.
	innermost := Bag new.
	interpreted := Bag new.
	open := Bag new.
	compactionsBefore := Smalltalk vm parameterAt: 62.
	process := [
	           [
	           (Delay forMilliseconds: 5) wait.
	           self sample ] repeat ] newProcess.
	process
		priority: 79;
		name: 'linux sampler';
		resume
]

{ #category : 'sampling' }
LPKernelSampler >> stop [

	process terminate.
	compactions := (Smalltalk vm parameterAt: 62) - compactionsBefore
]
