"
I am one process of the user space that LPForkKernel imitates.

- pid, parent: my number and the task that made me.
- program: the LPUserProgram instance that runs my C code. A forked child has a copy of its parent's; a vfork child has the same one.
- process, semaphore: the Pharo process my chain of contexts runs in, and what it waits on while another task runs.
- state: #ready, #running, #waiting (in wait4), #vfork (until the child ends) or #zombie.
- claim, saved: the ranges of memory I share the addresses of with my relatives by fork, and their contents while I am not in place. Both nil for a task that has its memory to itself.
- status, failure: how I ended.
"
Class {
	#name : 'LPForkTask',
	#superclass : 'Object',
	#instVars : [
		'pid',
		'parent',
		'program',
		'process',
		'semaphore',
		'state',
		'claim',
		'saved',
		'status',
		'failure'
	],
	#category : 'LinuxPharo-ForkExperiment',
	#package : 'LinuxPharo-ForkExperiment'
}

{ #category : 'accessing' }
LPForkTask >> claim [

	^ claim
]

{ #category : 'accessing' }
LPForkTask >> claim: ranges [

	claim := ranges
]

{ #category : 'accessing' }
LPForkTask >> failure [

	^ failure
]

{ #category : 'accessing' }
LPForkTask >> failure: aString [

	failure := aString
]

{ #category : 'initialization' }
LPForkTask >> initialize [

	super initialize.
	semaphore := Semaphore new.
	state := #ready
]

{ #category : 'accessing' }
LPForkTask >> parent [

	^ parent
]

{ #category : 'accessing' }
LPForkTask >> parent: aTask [

	parent := aTask
]

{ #category : 'accessing' }
LPForkTask >> pid [

	^ pid
]

{ #category : 'accessing' }
LPForkTask >> pid: anInteger [

	pid := anInteger
]

{ #category : 'accessing' }
LPForkTask >> process [

	^ process
]

{ #category : 'accessing' }
LPForkTask >> process: aProcess [

	process := aProcess
]

{ #category : 'accessing' }
LPForkTask >> program [

	^ program
]

{ #category : 'accessing' }
LPForkTask >> program: aProgram [

	program := aProgram
]

{ #category : 'accessing' }
LPForkTask >> saved [

	^ saved
]

{ #category : 'accessing' }
LPForkTask >> saved: aByteArray [

	saved := aByteArray
]

{ #category : 'accessing' }
LPForkTask >> semaphore [

	^ semaphore
]

{ #category : 'accessing' }
LPForkTask >> state [

	^ state
]

{ #category : 'accessing' }
LPForkTask >> state: aSymbol [

	state := aSymbol
]

{ #category : 'accessing' }
LPForkTask >> status [

	^ status
]

{ #category : 'accessing' }
LPForkTask >> status: anInteger [

	status := anInteger
]
