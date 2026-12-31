"
I check, without a kernel, that an interrupt is not lost between a device and a task: pending is a mask that a process above the tasks adds to while a task takes from it, and each of the two reads and writes it. I play both, and count. The machine is one that was never set up: only its mask is used.
"
Class {
	#name : 'LPPendingTest',
	#superclass : 'TestCase',
	#category : 'LinuxPharo-Machine-Tests',
	#package : 'LinuxPharo-Machine-Tests'
}

{ #category : 'tests' }
LPPendingTest >> testInterruptsRaisedFromAboveWhileATaskTakesThemAreNotLost [
	"A process above this one raises interrupts at moments of its own choosing, each only
	when it is not pending, and counts them; this one takes what is pending, in two parts,
	as fast as it can, and counts. Every interrupt that became pending is taken once."

	| machine raised taken finished count |
	machine := LPMachine basicNew.
	machine instVarNamed: 'pending' put: 0.
	raised := Array new: 30 withAll: 0.
	taken := Array new: 30 withAll: 0.
	finished := false.
	count := [ :bits |
	         0 to: 29 do: [ :bit |
		         (bits bitAnd: (1 bitShift: bit)) = 0 ifFalse: [ taken at: bit + 1 put: (taken at: bit + 1) + 1 ] ] ].
	[
	1 to: 3000 do: [ :number |
		| bit |
		bit := number * 7 \\ 30.
		(machine fn_pharo_host_irq_pending bitAnd: (1 bitShift: bit)) = 0 ifTrue: [
			raised at: bit + 1 put: (raised at: bit + 1) + 1.
			machine raisePending: (1 bitShift: bit) ].
		number \\ 3 = 0 ifTrue: [ (Delay forMilliseconds: 1) wait ] ].
	finished := true ] forkAt: Processor activeProcess priority + 1.
	[ finished and: [ machine fn_pharo_host_irq_pending = 0 ] ] whileFalse: [
		count value: (machine takePending: 16r15555555).
		count value: (machine takePending: -1) ].
	self assert: taken equals: raised.
	self assert: (raised inject: 0 into: [ :sum :each | sum + each ]) > 1000
]

{ #category : 'tests' }
LPPendingTest >> testPendingIsWrittenInTwoPlacesWhileAMachineRuns [
	"raisePending: and takePending: read and write with nothing but a primitive in between.
	Any other method that stored into pending would have to be looked at for what it does
	between its read and its write; the ones named here set it to 0 before a machine runs
	or after it."

	| writers index |
	index := LPMachine instVarIndexFor: 'pending'.
	writers := (LPMachine selectors select: [ :each | (LPMachine >> each) writesField: index ]) asSet.
	self assert: (writers includesAll: #( #raisePending: #takePending: )).
	self assert: (writers copyWithoutAll: #( #raisePending: #takePending: #initialize #start:withArguments: #startProcesses #stopProcesses )) isEmpty
]
