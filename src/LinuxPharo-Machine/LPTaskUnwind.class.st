"
I am signalled by LPMachine>>unwindTaskAndDo: and handled at the bottom of the task's process: the C calls of the task are dropped, and my block runs in their place.
"
Class {
	#name : 'LPTaskUnwind',
	#superclass : 'Exception',
	#instVars : [
		'block'
	],
	#category : 'LinuxPharo-Machine',
	#package : 'LinuxPharo-Machine'
}

{ #category : 'accessing' }
LPTaskUnwind >> block [

	^ block
]

{ #category : 'accessing' }
LPTaskUnwind >> block: aBlock [

	block := aBlock
]
