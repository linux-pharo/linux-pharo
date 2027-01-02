"
I am one task of a kernel that runs on an LPMachine: a process of the image, the semaphore it waits on while another task runs, the start of its C stack in the linear memory, its stack pointer while it does not run, and the object whose user code it runs, nil while it runs the kernel's.

A task that runs a program of its own, as the first task of a process and every thread does, also knows that program and the memory it runs in, which has to be told when the program is over (program:in:). The child of a vfork has none until it starts one: it borrows its parent's.

Exactly one task's process runs kernel code at any time. The others wait on their semaphores.
"
Class {
	#name : 'LPTask',
	#superclass : 'Object',
	#instVars : [
		'handle',
		'process',
		'semaphore',
		'stackTop',
		'stackPointer',
		'userCode',
		'program',
		'programMemory'
	],
	#category : 'LinuxPharo-Machine',
	#package : 'LinuxPharo-Machine'
}

{ #category : 'accessing' }
LPTask >> handle [

	^ handle
]

{ #category : 'accessing' }
LPTask >> handle: anInteger [

	handle := anInteger
]

{ #category : 'initialization' }
LPTask >> initialize [

	super initialize.
	semaphore := Semaphore new
]

{ #category : 'printing' }
LPTask >> printOn: aStream [

	aStream << 'task ' << handle printString
]

{ #category : 'accessing' }
LPTask >> takeUserCode [
	"Answer my user code and have none from now on. There is no place between the read and
	the write where another process can run, so of two that ask only one gets it."

	| taken |
	taken := userCode.
	userCode := nil.
	^ taken
]

{ #category : 'accessing' }
LPTask >> userCode [

	^ userCode
]

{ #category : 'accessing' }
LPTask >> userCode: anObject [

	userCode := anObject
]

{ #category : 'accessing' }
LPTask >> program [

	^ program
]

{ #category : 'accessing' }
LPTask >> program: aProgram in: aMemory [
	"I run aProgram from now on, in aMemory, and no longer what I ran before; nil for none."

	programMemory ifNotNil: [ programMemory remove: program ].
	program := aProgram.
	programMemory := aMemory.
	programMemory ifNotNil: [ programMemory add: program ]
]

{ #category : 'accessing' }
LPTask >> process [

	^ process
]

{ #category : 'accessing' }
LPTask >> process: aProcess [

	process := aProcess
]

{ #category : 'accessing' }
LPTask >> semaphore [

	^ semaphore
]

{ #category : 'accessing' }
LPTask >> stackTop [
	"Where my C stack starts: what the stack pointer is when I run for the first time."

	^ stackTop
]

{ #category : 'accessing' }
LPTask >> stackTop: anAddress [

	stackTop := anAddress
]

{ #category : 'accessing' }
LPTask >> stackPointer [

	^ stackPointer
]

{ #category : 'accessing' }
LPTask >> stackPointer: anAddress [

	stackPointer := anAddress
]
