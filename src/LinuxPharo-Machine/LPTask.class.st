"
I am one task of a kernel that runs on an LPMachine: a process of the image, the semaphore it waits on while another task runs, and the start of its C stack in the linear memory, and its stack pointer while it does not run.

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
		'stackPointer'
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
