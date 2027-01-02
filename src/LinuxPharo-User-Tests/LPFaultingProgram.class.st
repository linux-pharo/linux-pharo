"
I am a user program for LPUserFaultTest, written by hand in the form the translator gives its methods: memory is read and written with the accessors of ByteArray, a function pointer is looked up in the function table. Each of my functions takes one argument and does one thing that can fail; _start calls the one whose number it finds at its argument and hands what that answers to the kernel.
"
Class {
	#name : 'LPFaultingProgram',
	#superclass : 'LPUserProgram',
	#category : 'LinuxPharo-User-Tests',
	#package : 'LinuxPharo-User-Tests'
}

{ #category : 'accessing' }
LPFaultingProgram class >> functionNames [

	^ #( 'read' 'write' 'copy' 'fill' 'call' 'divide' 'nowhere' 'undefined' 'recurse' 'handler' 'mapping_handler' 'store_late' 'visit' )
]

{ #category : 'accessing' }
LPFaultingProgram class >> functionSelectors [
	"Numbers from 2 on, as in every program."

	^ #( nil ) , (self functionNames collect: [ :each | self selectorOf: each ])
]

{ #category : 'accessing' }
LPFaultingProgram class >> numberOf: aFunctionName [

	^ (self functionNames indexOf: aFunctionName) + 1
]

{ #category : 'accessing' }
LPFaultingProgram class >> selectorOf: aFunctionName [

	^ ('fn_' , aFunctionName , ':') asSymbol
]

{ #category : 'functions' }
LPFaultingProgram >> fn__start: aStackPointer [

	| result |
	result := self
		          perform: (functionTable at: (memory uint32AtOffset: aStackPointer))
		          with: (memory uint32AtOffset: aStackPointer + 4).
	^ kernel exitWith: result
]

{ #category : 'functions' }
LPFaultingProgram >> fn_call: aFunctionNumber [

	^ self perform: (functionTable at: aFunctionNumber) with: 7
]

{ #category : 'functions' }
LPFaultingProgram >> fn_copy: aLength [

	^ self fn_memcpy: 8192 _: 4096 _: aLength
]

{ #category : 'functions' }
LPFaultingProgram >> fn_divide: aNumber [

	^ 1000 // aNumber
]

{ #category : 'functions' }
LPFaultingProgram >> fn_fill: anAddress [

	self clearMemoryAt: anAddress size: 64.
	^ 0
]

{ #category : 'functions' }
LPFaultingProgram >> fn_handler: aSignal [

	^ kernel handled: aSignal
]

{ #category : 'functions' }
LPFaultingProgram >> fn_mapping_handler: aSignal [
	"What a program does that gets its memory when it first touches it."

	memory := (ByteArray new: 1048576)
		          replaceFrom: 1 to: memory size with: memory startingAt: 1;
		          yourself.
	memory uint32AtOffset: 65536 put: 42.
	^ kernel handled: aSignal
]

{ #category : 'functions' }
LPFaultingProgram >> fn_nowhere: aNumber [

	^ self unreachable
]

{ #category : 'functions' }
LPFaultingProgram >> fn_read: anAddress [

	^ (memory uint32AtOffset: anAddress) + 1
]

{ #category : 'functions' }
LPFaultingProgram >> fn_recurse: aNumber [
	"A function with a variable on the C stack that never stops calling itself."

	| result |
	stackPointer := stackPointer - 64.
	memory uint32AtOffset: stackPointer put: aNumber.
	result := self fn_recurse: aNumber + 1.
	stackPointer := stackPointer + 64.
	^ result
]

{ #category : 'functions' }
LPFaultingProgram >> fn_store_late: aValue [
	"The memory is on the stack while the value is computed."

	memory uint32AtOffset: 4096 put: (kernel interruptedWhileAnswering: aValue).
	^ memory uint32AtOffset: 4096
]

{ #category : 'functions' }
LPFaultingProgram >> fn_visit: aNumber [
	"The memory is the receiver of a method that runs for a while. Answers the byte at
	address 1 as that method finds it after an interrupt."

	| found |
	found := 0.
	memory doWithIndex: [ :byte :index |
		index = 1 ifTrue: [ kernel interruptedWhileAnswering: 0 ].
		index = 2 ifTrue: [ found := byte ] ].
	^ found
]

{ #category : 'functions' }
LPFaultingProgram >> fn_undefined: aNumber [

	^ self perform: #fn_this_is_not_there: with: aNumber
]

{ #category : 'functions' }
LPFaultingProgram >> fn_write: anAddress [

	memory uint32AtOffset: anAddress put: 5.
	^ 1
]
