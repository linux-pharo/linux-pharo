"
I am signalled in the process that started an LPMachine when one of its tasks stopped with an error. A task is a process of its own, so its error would not reach the starter otherwise.

- cause: the error as it was signalled in the task.
- task: the handle of that task.

The task's process is left suspended where the error happened, and signalerContext answers that place. Whoever handles me can therefore walk the C calls that were running, or open a debugger on them.
"
Class {
	#name : 'LPMachineError',
	#superclass : 'Error',
	#instVars : [
		'cause',
		'task'
	],
	#category : 'LinuxPharo-Machine',
	#package : 'LinuxPharo-Machine'
}

{ #category : 'accessing' }
LPMachineError >> cause [

	^ cause
]

{ #category : 'accessing' }
LPMachineError >> cause: anError [

	cause := anError
]

{ #category : 'accessing' }
LPMachineError >> messageText [

	^ messageText ifNil: [ 'task ' , task printString , ': ' , cause description ]
]

{ #category : 'accessing' }
LPMachineError >> signalerContext [
	"Where the task was when its error was signalled, not where I was."

	^ cause signalerContext
]

{ #category : 'accessing' }
LPMachineError >> task [

	^ task
]

{ #category : 'accessing' }
LPMachineError >> task: aHandle [

	task := aHandle
]
