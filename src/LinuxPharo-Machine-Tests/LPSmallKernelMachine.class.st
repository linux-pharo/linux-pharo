"
I am the machine the small kernel of checks/small-kernel runs on in the tests: an LPMachine that also answers the few functions its scenarios ask of the test itself (test_...).

The class side translates the small kernel once per image. It finds the bitcode in the directory named by the environment variable LINUX_PHARO_SMALL_KERNEL, where checks/small-kernel/check.sh puts it.
"
Class {
	#name : 'LPSmallKernelMachine',
	#superclass : 'LPMachine',
	#classInstVars : [
		'translated'
	],
	#category : 'LinuxPharo-Machine-Tests',
	#package : 'LinuxPharo-Machine-Tests'
}

{ #category : 'translating' }
LPSmallKernelMachine class >> bitcodeDirectory [

	^ (OSEnvironment current at: 'LINUX_PHARO_SMALL_KERNEL' ifAbsent: [
		   self error: 'Set LINUX_PHARO_SMALL_KERNEL to the directory with small-kernel.bc (see checks/small-kernel)' ])
		  asFileReference
]

{ #category : 'translating' }
LPSmallKernelMachine class >> flagInImage [
	"The small kernel as it is meant: the image keeps the flag that enables interrupts."

	^ self translated: 'small-kernel.bc'
]

{ #category : 'translating' }
LPSmallKernelMachine class >> flagInMemory [
	"The small kernel compiled to keep that flag in its own memory and to ask for what is pending."

	^ self translated: 'small-kernel-memflag.bc'
]

{ #category : 'translating' }
LPSmallKernelMachine class >> translated: aFileName [
	"The class whose methods are the functions of that bitcode file; its instances are machines."

	^ (translated ifNil: [ translated := Dictionary new ]) at: aFileName ifAbsentPut: [
		  L2PModuleCompiler new
			  machineSuperclass: self;
			  compile: (L2PBitcodeReader readFile: (self bitcodeDirectory / aFileName) fullName) ]
]

{ #category : 'host - test' }
LPSmallKernelMachine >> fn_test_long_primitive [
	"void test_long_primitive(void): copy a megabyte of the memory onto itself, in one
	primitive. No process of the image runs before it has ended."

	memory replaceFrom: 1 to: 1048576 with: memory startingAt: 1.
	^ 0
]

{ #category : 'host - test' }
LPSmallKernelMachine >> fn_test_restart_count [
	"unsigned long test_restart_count(void)"

	^ restartCount
]

{ #category : 'host - test' }
LPSmallKernelMachine >> fn_test_unwind: aCode [
	"void test_unwind(int code): drop the task's C calls and halt from the bottom of its
	process, with 1000 more when the C stack is not back where the task's stack starts."

	^ self unwindTaskAndDo: [
		  self fn_pharo_host_halt: aCode + (stackPointer = current stackTop
				   ifTrue: [ 0 ]
				   ifFalse: [ 1000 ]) ]
]

{ #category : 'host - test' }
LPSmallKernelMachine >> fn_test_user_code: aFlag [
	"void test_user_code(int on)"

	self userCode: (aFlag = 0
			 ifTrue: [ nil ]
			 ifFalse: [ self ]).
	^ 0
]

{ #category : 'host - test' }
LPSmallKernelMachine >> fn_test_wait: aNumberOfMilliseconds _: inUserCode [
	"unsigned long test_wait(unsigned long ms, int in_user_code): wait in the image, as
	user code that says so (in_user_code 0) or without saying so. Answer 1 when the wait
	ended before its time."

	| start early |
	inUserCode = 0 ifTrue: [ self userCode: nil ].
	start := Time microsecondClockValue.
	(Delay forMilliseconds: aNumberOfMilliseconds) wait.
	early := Time microsecondClockValue - start < (aNumberOfMilliseconds * 1000).
	inUserCode = 0 ifTrue: [ self userCode: self ].
	^ early
		  ifTrue: [ 1 ]
		  ifFalse: [ 0 ]
]

{ #category : 'user code' }
LPSmallKernelMachine >> failedInUserCode: anError [
	"An error while a task of mine runs user code. The small kernel has no programs, so it
	is a mistake of the kernel or of the machine."

	^ self failedWith: anError inTask: current handle
]

{ #category : 'user code' }
LPSmallKernelMachine >> interruptedInUserCode [
	"An interrupt is pending while a task of mine runs user code: enter the small kernel."

	self fn_user_interrupt
]

{ #category : 'accessing' }
LPSmallKernelMachine >> result: anIndex [
	"What a scenario left in results[anIndex]. Only after the machine has stopped."

	^ self call: 'result' withArguments: { anIndex }
]

{ #category : 'accessing' }
LPSmallKernelMachine >> samples [
	"What a scenario left in samples[]. Only after the machine has stopped."

	^ (0 to: (self call: 'sample_count') - 1) collect: [ :index | self call: 'sample' withArguments: { index } ]
]
