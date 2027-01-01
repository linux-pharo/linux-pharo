"
I am the superclass of the program that the fork experiment runs. Besides what LPUserProgram answers, I answer the C functions that fork.c declares as __test_...: each puts contexts of Smalltalk code, not of translated C, between the frames of the C program, so that a fork below them has to copy an unwind context, a handler context, a block or an exception.

- marks: what __test_setjmp remembered, by number: the calling context, and its pc and stack depth at the call. Contexts, so a copy of me for a forked child has them mapped to the child's chain (mapContextsWith:).
- ensureRuns: how often the ensure block of __test_ensure ran in this thread.
"
Class {
	#name : 'LPForkProgram',
	#superclass : 'LPUserProgram',
	#instVars : [
		'marks',
		'ensureRuns'
	],
	#category : 'LinuxPharo-ForkExperiment',
	#package : 'LinuxPharo-ForkExperiment'
}

{ #category : 'private' }
LPForkProgram >> call: aFunctionNumber with: anArgument [
	"What an indirect call in translated code does."

	^ self perform: (functionTable at: aFunctionNumber) with: anArgument
]

{ #category : 'test functions' }
LPForkProgram >> fn___test_block_return: aFunctionNumber _: anArgument [
	"long __test_block_return(long (*fn)(long), long arg): fn(arg) + 1, returned from this
	method by a block that is not inlined."

	#( 1 ) do: [ :one | ^ (self call: aFunctionNumber with: anArgument) + one ].
	^ 0
]

{ #category : 'test functions' }
LPForkProgram >> fn___test_catch: aFunctionNumber _: anArgument [
	"long __test_catch(long (*fn)(long), long arg): fn(arg), or the code of a __test_raise
	below it."

	^ [ self call: aFunctionNumber with: anArgument ]
		  on: LPForkSignal
		  do: [ :signal | signal return: signal code ]
]

{ #category : 'test functions' }
LPForkProgram >> fn___test_claim_size [
	"long __test_claim_size(void): the bytes a fork would copy now."

	^ kernel claimSize
]

{ #category : 'test functions' }
LPForkProgram >> fn___test_ensure: aFunctionNumber _: anArgument [
	"long __test_ensure(long (*fn)(long), long arg): fn(arg), inside an unwind context."

	^ [ self call: aFunctionNumber with: anArgument ] ensure: [ ensureRuns := ensureRuns + 1 ]
]

{ #category : 'test functions' }
LPForkProgram >> fn___test_ensure_runs [
	"long __test_ensure_runs(void)"

	^ ensureRuns
]

{ #category : 'test functions' }
LPForkProgram >> fn___test_handler: aFunctionNumber _: anArgument [
	"long __test_handler(long (*fn)(long), long arg): fn(arg), called from the handler block
	of an exception that is being handled."

	^ [ LPForkSignal new signal ]
		  on: LPForkSignal
		  do: [ :signal | signal return: (self call: aFunctionNumber with: anArgument) ]
]

{ #category : 'test functions' }
LPForkProgram >> fn___test_longjmp: aNumber _: aValue [
	"long __test_longjmp(long id, long value): go back to where __test_setjmp(id) returned
	and let it return value. Does not return."

	| mark target |
	mark := marks at: aNumber.
	target := mark first.
	target pc: mark second.
	target stackp: mark third.
	target resume: aValue
]

{ #category : 'test functions' }
LPForkProgram >> fn___test_raise: aCode [
	"long __test_raise(long code): does not return."

	^ LPForkSignal new
		  code: aCode;
		  signal
]

{ #category : 'test functions' }
LPForkProgram >> fn___test_setjmp: aNumber [
	"long __test_setjmp(long id): 0 now, and later what __test_longjmp(id, value) passes."

	| caller |
	caller := thisContext sender.
	marks at: aNumber put: {
			caller.
			caller pc.
			caller stackPtr }.
	^ 0
]

{ #category : 'copying' }
LPForkProgram >> mapContextsWith: aCopier [
	"I am the copy for a forked child: point what I remember at the child's chain."

	marks := marks collect: [ :each |
		         {
			         (aCopier mapped: each first).
			         each second.
			         each third } ]
]

{ #category : 'copying' }
LPForkProgram >> postCopy [

	super postCopy.
	marks := marks copy
]

{ #category : 'initialization' }
LPForkProgram >> setKernel: aKernel memory: aByteArray stackPointer: anAddress dataBase: aBase [

	super setKernel: aKernel memory: aByteArray stackPointer: anAddress dataBase: aBase.
	marks := Dictionary new.
	ensureRuns := 0
]
