"
I am signalled when the kernel asks its host to stop the machine (halt, power off, restart). Whoever started the kernel catches me; my code is what the kernel passed.
"
Class {
	#name : 'LPKernelHalted',
	#superclass : 'Exception',
	#instVars : [
		'code'
	],
	#category : 'LinuxPharo-Kernel',
	#package : 'LinuxPharo-Kernel'
}

{ #category : 'accessing' }
LPKernelHalted >> code [

	^ code
]

{ #category : 'accessing' }
LPKernelHalted >> code: anInteger [

	code := anInteger
]
