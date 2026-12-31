"
I am signalled by LPFakeKernel when the program it runs calls exit or exit_group. My code is the exit status the program passed.
"
Class {
	#name : 'LPProgramExited',
	#superclass : 'Exception',
	#instVars : [
		'code'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'accessing' }
LPProgramExited >> code [

	^ code
]

{ #category : 'accessing' }
LPProgramExited >> code: anInteger [

	code := anInteger
]
