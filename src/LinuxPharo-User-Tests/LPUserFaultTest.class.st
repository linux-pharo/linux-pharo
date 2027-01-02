"
I check what becomes of an error in a user program's code: the kernel is told what the program did, at which address and in which function, and the machine goes on. With a real kernel, tools/user/fault.c and faults.sh check the same in every boot.
"
Class {
	#name : 'LPUserFaultTest',
	#superclass : 'TestCase',
	#instVars : [
		'machine'
	],
	#category : 'LinuxPharo-User-Tests',
	#package : 'LinuxPharo-User-Tests'
}

{ #category : 'helpers' }
LPUserFaultTest >> assert: aName with: anArgument endsWith: aFault at: anAddress in: aFunctionName [
	"The program's stack pointer starts at 8192, and its memory ends at 16384."

	machine := LPFaultingMachine new.
	self assert: (machine runFunction: aName with: anArgument) equals: #ended.
	self assert: machine faults size equals: 1.
	self assert: machine faults first equals: {
			8192.
			aFault.
			anAddress.
			aFunctionName }
]

{ #category : 'tests' }
LPUserFaultTest >> testAnotherMemoryDuringAnInterrupt [
	"Another thread makes the memory grow while this one is in the middle of something
	that holds the ByteArray: what goes on afterwards uses the new one."

	machine := LPFaultingMachine new.
	self assert: (machine runFunction: 'store_late' with: 77) equals: 77.
	machine := LPFaultingMachine new.
	self assert: (machine runFunction: 'visit' with: 0) equals: 99
]

{ #category : 'tests' }
LPUserFaultTest >> testAFunctionPointerToNowhere [
	"The table of functions ends, or holds nothing at 0 and 1."

	self assert: 'call' with: 16r7FFFFFF0 endsWith: 0 at: 16r7FFFFFF0 in: 'call'.
	self assert: 'call' with: 0 endsWith: 0 at: 0 in: 'call'.
	self assert: 'call' with: 1 endsWith: 0 at: 0 in: 'call'
]

{ #category : 'tests' }
LPUserFaultTest >> testAHandlerGoesOnWithWhatFailed [
	"The handler maps the memory that was missing; the load is done again, in the
	ByteArray that is the memory now, and the function goes on with its value."

	machine := LPFaultingMachine new.
	machine handler: (LPFaultingProgram numberOf: 'mapping_handler').
	self assert: (machine runFunction: 'read' with: 65536) equals: 43.
	self assert: machine handlerCalls equals: 1.
	self assert: machine faults size equals: 1
]

{ #category : 'tests' }
LPUserFaultTest >> testAHandlerThatChangesNothing [
	"What failed fails again, from the same place and with no more calls below it."

	machine := LPFaultingMachine new.
	machine handler: (LPFaultingProgram numberOf: 'handler').
	self assert: (machine runFunction: 'write' with: 65536) equals: #ended.
	self assert: machine handlerCalls equals: 3.
	self assert: machine faults size equals: 4.
	self assert: machine faults asSet size equals: 1
]

{ #category : 'tests' }
LPUserFaultTest >> testAnAddressOutsideOfTheMemory [

	self assert: 'read' with: 16384 endsWith: 0 at: 16384 in: 'read'.
	self assert: 'read' with: 16rFFFFFFF0 endsWith: 0 at: 16rFFFFFFF0 in: 'read'.
	self assert: 'write' with: 16382 endsWith: 0 at: 16382 in: 'write'.
	self assert: 'copy' with: 8193 endsWith: 0 at: 16384 in: 'copy'.
	self assert: 'fill' with: 16352 endsWith: 0 at: 16384 in: 'fill'.
	self assert: 'fill' with: 20000 endsWith: 0 at: 20000 in: 'fill'
]

{ #category : 'tests' }
LPUserFaultTest >> testCodeThatIsNone [

	self assert: 'nowhere' with: 1 endsWith: 2 at: 0 in: 'nowhere'.
	self assert: 'undefined' with: 1 endsWith: 2 at: 0 in: 'undefined'
]

{ #category : 'tests' }
LPUserFaultTest >> testDivisionByZero [

	self assert: 'divide' with: 0 endsWith: 1 at: 0 in: 'divide'.
	machine := LPFaultingMachine new.
	self assert: (machine runFunction: 'divide' with: 10) equals: 100
]

{ #category : 'tests' }
LPUserFaultTest >> testAnErrorInTheKernelStopsTheMachine [
	"The mark of user code tells the two apart."

	machine := LPFaultingMachine new.
	self should: [ machine run: 'kernelError' ] raise: LPMachineError
]

{ #category : 'tests' }
LPUserFaultTest >> testTheStackPointerLeftTheMemory [
	"A recursion without end goes down through address 0. The kernel gets an address."

	| fault |
	machine := LPFaultingMachine new.
	self assert: (machine runFunction: 'recurse' with: 0) equals: #ended.
	fault := machine faults first.
	self assert: fault first equals: 16r100000000 - 64.
	self assert: fault second equals: 0.
	self assert: fault third equals: 16r100000000 - 64.
	self assert: fault fourth equals: 'recurse'
]
