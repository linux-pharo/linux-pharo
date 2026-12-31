"
I am the machine a translated Linux kernel runs on: the host of arch/pharo.

The kernel's functions are methods of a subclass of mine that llvm2pharo creates (L2PModuleCompiler>>machineSuperclass:). What arch/pharo asks of its host it declares as C functions without a body, in arch/pharo/include/asm/host.h; a call of one arrives here as a message, fn_<name> with one keyword part per argument. Addresses are offsets into the linear memory.

- commandLine: the kernel command line, a String.
- output: the stream the console writes to; the standard output unless set.

	machine := (compiler machineSuperclass: LPKernelMachine; compile: module) new.
	machine commandLine: 'console=pharo'.
	machine boot

A call of a C function that nothing defines and I do not answer stops with the function's name. cStack answers the C functions that are running, innermost first.
"
Class {
	#name : 'LPKernelMachine',
	#superclass : 'L2PMachine',
	#instVars : [
		'commandLine',
		'output'
	],
	#category : 'LinuxPharo-Kernel',
	#package : 'LinuxPharo-Kernel'
}

{ #category : 'running' }
LPKernelMachine >> boot [
	"Call start_kernel. Answer the code the kernel halted with, or nil when start_kernel returned."

	^ [
	  self call: 'start_kernel'.
	  nil ]
		  on: LPKernelHalted
		  do: [ :halted | halted return: halted code ]
]

{ #category : 'inspecting' }
LPKernelMachine >> cStackFrom: aContext [
	"The names of the C functions on the way to aContext, innermost first."

	| names context |
	names := OrderedCollection new.
	context := aContext.
	[ context isNil ] whileFalse: [
		(context receiver == self and: [ context selector beginsWith: 'fn_' ]) ifTrue: [
			names add: ((context selector copyFrom: 4 to: context selector size) copyUpTo: $:) ].
		context := context sender ].
	^ names
]

{ #category : 'accessing' }
LPKernelMachine >> commandLine [

	^ commandLine ifNil: [ '' ]
]

{ #category : 'accessing' }
LPKernelMachine >> commandLine: aString [

	commandLine := aString
]

{ #category : 'reflective operations' }
LPKernelMachine >> doesNotUnderstand: aMessage [
	"A C function that the kernel declares, nothing defines and I do not answer."

	(aMessage selector beginsWith: 'fn_') ifFalse: [ ^ super doesNotUnderstand: aMessage ].
	^ self error: 'The kernel called a function that is not defined: '
		  , ((aMessage selector copyFrom: 4 to: aMessage selector size) copyUpTo: $:)
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_clock_ns [
	"unsigned long long pharo_host_clock_ns(void)"

	^ Time primUTCMicrosecondsClock * 1000
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_command_line: anAddress _: aSize [
	"void pharo_host_command_line(char *buf, unsigned int size)"

	| bytes count |
	bytes := self commandLine asByteArray.
	count := bytes size min: aSize - 1.
	memory replaceFrom: anAddress + 1 to: anAddress + count with: bytes startingAt: 1.
	memory at: anAddress + count + 1 put: 0.
	^ 0
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_console_write: anAddress _: aLength [
	"void pharo_host_console_write(const char *s, unsigned int len)"

	self output
		nextPutAll: (memory copyFrom: anAddress + 1 to: anAddress + aLength) asString;
		flush.
	^ 0
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_halt: aCode [
	"void pharo_host_halt(int code)"

	^ LPKernelHalted new
		  code: aCode;
		  signal
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_memory_size [
	"unsigned long pharo_host_memory_size(void)"

	^ memory size
]

{ #category : 'accessing' }
LPKernelMachine >> output [

	^ output ifNil: [ output := Stdio stdout ]
]

{ #category : 'accessing' }
LPKernelMachine >> output: aStream [

	output := aStream
]
