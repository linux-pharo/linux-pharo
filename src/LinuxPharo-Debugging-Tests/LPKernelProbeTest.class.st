"
I check what LPKernelProbe promises, on a kernel of three functions.
"
Class {
	#name : 'LPKernelProbeTest',
	#superclass : 'TestCase',
	#instVars : [
		'machine',
		'probe'
	],
	#category : 'LinuxPharo-Debugging-Tests',
	#package : 'LinuxPharo-Debugging-Tests'
}

{ #category : 'running' }
LPKernelProbeTest >> setUp [

	super setUp.
	LPProbedMachine
		initialMemory: (ByteArray new: 1024);
		memorySize: 1024;
		functionSelectors: #(  );
		selectorsByName: (Dictionary newFrom: {
					 ('double' -> #fn_double:).
					 ('store' -> #fn_store:_:).
					 ('run' -> #fn_run) }).
	machine := LPProbedMachine new.
	probe := LPKernelProbe on: machine
]

{ #category : 'running' }
LPKernelProbeTest >> tearDown [

	probe ifNotNil: [ probe remove ].
	LPProbedMachine selectors do: [ :each | (each beginsWith: 'probed_') ifTrue: [ LPProbedMachine removeSelector: each ] ].
	super tearDown
]

{ #category : 'tests' }
LPKernelProbeTest >> testCounts [

	probe count: #( 'double' 'run' ).
	self assert: machine fn_run equals: 10100.
	self assert: (probe counts at: 'double') equals: 100.
	self assert: (probe counts at: 'run') equals: 1
]

{ #category : 'tests' }
LPKernelProbeTest >> testReplaceWhileItRuns [
	"The call that is open goes on; its next call of the function finds the new one."

	| calls |
	calls := 0.
	probe at: 'store' do: [ :arguments |
		calls := calls + 1.
		calls = 50 ifTrue: [ probe replace: 'double' with: [ :number | 0 ] ] ].
	self assert: machine fn_run equals: (1 to: 50) sum * 2
]

{ #category : 'tests' }
LPKernelProbeTest >> testRemovePutsTheFunctionBack [

	| original |
	original := LPProbedMachine >> #fn_double:.
	probe replace: 'double' with: [ :number | 7 ].
	self assert: (machine fn_double: 2) equals: 7.
	probe remove.
	self assert: LPProbedMachine >> #fn_double: identicalTo: original.
	self assert: (machine fn_double: 2) equals: 4
]

{ #category : 'tests' }
LPKernelProbeTest >> testReplaceChecksTheNumberOfArguments [

	self should: [ probe replace: 'double' with: [ 0 ] ] raise: Error
]

{ #category : 'tests' }
LPKernelProbeTest >> testStop [

	| result ended |
	ended := Semaphore new.
	probe stopAt: 'store' when: [ :arguments | arguments first = 20 ].
	[
	result := machine fn_run.
	ended signal ] forkAt: Processor activePriority - 1.
	self assert: (probe waitForStop: 10 seconds).
	self assert: probe arguments equals: #( 20 64 ).
	self assert: probe stack asArray equals: #( 'store' 'run' ).
	self assert: (probe uint32At: 64) equals: 90.
	self assert: result isNil.
	probe uint32At: 64 put: 0.
	probe proceed.
	self assert: (ended waitTimeoutSeconds: 10) not.
	self assert: result equals: 10010
]

{ #category : 'tests' }
LPKernelProbeTest >> testUnknownFunction [

	self should: [ probe count: #( 'no_such_function' ) ] raise: Error
]

{ #category : 'tests' }
LPKernelProbeTest >> testWatch [

	| watched |
	watched := probe watchFrom: 66 to: 67.
	machine fn_store: 1 _: 60.
	machine fn_store: 1 _: 64.
	watched remove.
	machine fn_store: 1 _: 64.
	self assert: watched writes size equals: 1.
	self assert: watched writes first key equals: 64.
	self assert: watched writes first value equals: #( 'store' ).
	self assert: (machine memory uint32AtOffset: 64) equals: 2
]

{ #category : 'tests' }
LPKernelProbeTest >> testWatchWhileProgramsAreServed [
	"The kernel copies between its memory and a program's while its memory is watched."

	| watched |
	machine fn_store: 7 _: 64.
	machine fn_pharo_host_user_switch: (machine fn_pharo_host_user_create: 8192).
	watched := probe watchFrom: 128 to: 132.
	self assert: (machine fn_pharo_host_user_write: 4112 _: 60 _: 12) equals: 0.
	self assert: (machine fn_pharo_host_user_read: 124 _: 4112 _: 12) equals: 0.
	watched remove.
	self assert: (machine memory uint32AtOffset: 128) equals: 7.
	self assert: watched writes size equals: 1
]
