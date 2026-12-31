"
I am the exception that the test functions of LPForkProgram signal and handle. My code is the value the C program passed to __test_raise.
"
Class {
	#name : 'LPForkSignal',
	#superclass : 'Exception',
	#instVars : [
		'code'
	],
	#category : 'LinuxPharo-ForkExperiment',
	#package : 'LinuxPharo-ForkExperiment'
}

{ #category : 'accessing' }
LPForkSignal >> code [

	^ code
]

{ #category : 'accessing' }
LPForkSignal >> code: anInteger [

	code := anInteger
]
