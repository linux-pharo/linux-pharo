"
I am what the Docker server keeps for one docker exec: its id, the container and the process in its guest, and what the client wants of the process's input and output.
"
Class {
	#name : 'LPDockerExec',
	#superclass : 'Object',
	#instVars : [
		'id',
		'container',
		'process',
		'attached',
		'detachKeys'
	],
	#category : 'LinuxPharo-Docker',
	#package : 'LinuxPharo-Docker'
}

{ #category : 'instance creation' }
LPDockerExec class >> on: aContainer request: aDictionary [
	"aDictionary is the body of POST /containers/{id}/exec."

	^ self new setContainer: aContainer request: aDictionary
]

{ #category : 'accessing' }
LPDockerExec >> attached [
	"Which of #input, #output and #error the client asked for."

	^ attached
]

{ #category : 'accessing' }
LPDockerExec >> container [

	^ container
]

{ #category : 'accessing' }
LPDockerExec >> detachKeys [

	^ detachKeys
]

{ #category : 'accessing' }
LPDockerExec >> failureText [
	"What Docker writes to the output when the process could not be started."

	^ process failure
		  ifNil: [ '' ]
		  ifNotNil: [ :reason | 'OCI runtime exec failed: exec failed: unable to start container process: ' , reason , String crlf ]
]

{ #category : 'accessing' }
LPDockerExec >> id [

	^ id
]

{ #category : 'initialization' }
LPDockerExec >> initialize [

	super initialize.
	id := LPDockerContainer newId
]

{ #category : 'responses' }
LPDockerExec >> inspection [
	"What GET /exec/{id}/json answers."

	^ Dictionary newFrom: {
			  ('ID' -> id).
			  ('Running' -> process isRunning).
			  ('ExitCode' -> process exitCode).
			  ('ProcessConfig' -> (Dictionary newFrom: {
						    ('tty' -> process terminal).
						    ('entrypoint' -> process command first).
						    ('arguments' -> process command allButFirst).
						    ('privileged' -> false) })).
			  ('OpenStdin' -> (attached includes: #input)).
			  ('OpenStderr' -> (attached includes: #error)).
			  ('OpenStdout' -> (attached includes: #output)).
			  ('CanRemove' -> false).
			  ('ContainerID' -> container id).
			  ('DetachKeys' -> detachKeys).
			  ('Pid' -> (process isRunning ifTrue: [ process number ] ifFalse: [ 0 ])) }
]

{ #category : 'accessing' }
LPDockerExec >> process [

	^ process
]

{ #category : 'initialization' }
LPDockerExec >> setContainer: aContainer request: aDictionary [

	container := aContainer.
	attached := { ('AttachStdin' -> #input). ('AttachStdout' -> #output). ('AttachStderr' -> #error) }
		            select: [ :each | (aDictionary at: each key ifAbsent: [ false ]) == true ]
		            thenCollect: [ :each | each value ].
	detachKeys := (aDictionary at: 'DetachKeys' ifAbsent: [ nil ]) ifNil: [ '' ].
	process := aContainer guest newProcess: (aDictionary at: 'Cmd').
	process
		environment: ((aDictionary at: 'Env' ifAbsent: [ nil ]) ifNil: [ #(  ) ]);
		terminal: (aDictionary at: 'Tty' ifAbsent: [ false ]) == true;
		takesInput: (attached includes: #input).
	LPDockerContainer size: (aDictionary at: 'ConsoleSize' ifAbsent: [ nil ]) of: process.
	"Without one of its own it starts where the container does."
	process directory: (((aDictionary at: 'WorkingDir' ifAbsent: [ nil ]) ifNil: [ '' ]) ifEmpty: [ aContainer guest process directory ])
]
