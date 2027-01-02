"
I am the kernel of LPUserFaultTest: a kernel machine without a translated kernel. My task runs one function of an LPFaultingProgram. I note what the program did wrong (faults) and do with it what a kernel does: stop, or hand out a signal frame when the test has set a handler.
"
Class {
	#name : 'LPFaultingMachine',
	#superclass : 'LPKernelMachine',
	#instVars : [
		'faults',
		'handler',
		'frame',
		'handled',
		'functionNumber',
		'argument'
	],
	#category : 'LinuxPharo-User-Tests',
	#package : 'LinuxPharo-User-Tests'
}

{ #category : 'accessing' }
LPFaultingMachine class >> newMemory [

	^ ByteArray new: 65536
]

{ #category : 'accessing' }
LPFaultingMachine class >> selectorOf: aFunctionName [

	^ aFunctionName asSymbol
]

{ #category : 'accessing' }
LPFaultingMachine class >> signatureOf: aFunctionName [

	^ #( 32 )
]

{ #category : 'host' }
LPFaultingMachine >> exitWith: aValue [

	^ self stopWith: aValue
]

{ #category : 'accessing' }
LPFaultingMachine >> faults [
	"One Array for each: the stack pointer, what it was, the address, the function."

	^ faults
]

{ #category : 'host' }
LPFaultingMachine >> fn_pharo_signal_frame [

	| address |
	address := frame.
	frame := 0.
	^ address
]

{ #category : 'host' }
LPFaultingMachine >> fn_pharo_syscall: aStackPointer _: aNumber _: a0 _: a1 _: a2 _: a3 _: a4 _: a5 [
	"Only rt_sigreturn comes here."

	^ 0
]

{ #category : 'host' }
LPFaultingMachine >> fn_pharo_user_fault: aStackPointer _: aFault _: anAddress [

	self fn_pharo_host_fault_function: 0 _: 16.
	faults add: {
			aStackPointer.
			aFault.
			anAddress.
			((memory first: 16) copyUpTo: 0) asString }.
	(handler isNil or: [ handled notNil and: [ handled > 2 ] ]) ifTrue: [ ^ self stopWith: #ended ].
	frame := aStackPointer - 64.
	self programMemory uint32AtOffset: frame put: handler.
	self programMemory uint32AtOffset: frame + 4 put: 11.
	^ 0
]

{ #category : 'host' }
LPFaultingMachine >> fn_pharo_user_interrupt: aStackPointer [
	"The program maps memory in another thread, and another ByteArray holds it from now on.
	The byte at address 1 tells the two apart."

	user := (ByteArray new: 32768)
		        replaceFrom: 1 to: user size with: user startingAt: 1;
		        at: 2 put: 99;
		        yourself.
	(self programIn: thisContext) memory: user
]

{ #category : 'host' }
LPFaultingMachine >> interruptedWhileAnswering: aValue [
	"Something slow that a function computes, during which an interrupt arrives."

	(self programIn: thisContext) interruptedInUserCode.
	^ aValue
]

{ #category : 'host' }
LPFaultingMachine >> programIn: aContext [

	| context |
	context := aContext.
	[ context receiver isKindOf: LPUserProgram ] whileFalse: [ context := context sender ].
	^ context receiver
]

{ #category : 'host' }
LPFaultingMachine >> handled: aSignal [

	handled := (handled ifNil: [ 0 ]) + 1.
	^ 0
]

{ #category : 'accessing' }
LPFaultingMachine >> handlerCalls [

	^ handled ifNil: [ 0 ]
]

{ #category : 'accessing' }
LPFaultingMachine >> handler: aNumber [
	"The number of the program's function that gets the signal."

	handler := aNumber
]

{ #category : 'running' }
LPFaultingMachine >> kernelError [
	"The kernel's own code reads beyond the end of its memory."

	^ memory uint32AtOffset: memory size
]

{ #category : 'running' }
LPFaultingMachine >> main [

	| program |
	userMemory := LPUserMemory new: 16384.
	user := userMemory bytes.
	program := LPFaultingProgram on: self memory: user stackPointer: 8192 dataBase: 0.
	userMemory add: program.
	user uint32AtOffset: 8192 put: functionNumber.
	user uint32AtOffset: 8196 put: argument.
	^ program start
]

{ #category : 'accessing' }
LPFaultingMachine >> programMemory [
	"The program's memory: a handler may have put another in place."

	^ (self programIn: thisContext) memory
]

{ #category : 'running' }
LPFaultingMachine >> runFunction: aName with: aNumber [
	"Answer what the function answered, or #ended when the kernel ended the program."

	faults := OrderedCollection new.
	frame := 0.
	functionNumber := LPFaultingProgram numberOf: aName.
	argument := aNumber.
	^ self run: 'main'
]
