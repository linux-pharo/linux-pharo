"
I am a kernel of three functions, written by hand, for the tests of LPKernelProbe: run calls double 100 times and keeps the sum at address 64.
"
Class {
	#name : 'LPProbedMachine',
	#superclass : 'LPKernelMachine',
	#category : 'LinuxPharo-Debugging-Tests',
	#package : 'LinuxPharo-Debugging-Tests'
}

{ #category : 'testing' }
LPProbedMachine >> fn_double: aNumber [

	^ aNumber * 2
]

{ #category : 'testing' }
LPProbedMachine >> fn_run [

	1 to: 100 do: [ :index | self fn_store: (self fn_double: index) _: 64 ].
	^ self memory uint32AtOffset: 64
]

{ #category : 'testing' }
LPProbedMachine >> fn_store: aNumber _: anAddress [

	memory uint32AtOffset: anAddress put: (memory uint32AtOffset: anAddress) + aNumber.
	^ 0
]
