"
I debug the kernel of one machine while it runs. A C function of the kernel is a method, so I can put something in front of it, replace it, and look at the calls that are open, without building or booting the kernel again. C functions are named as in the source.

	probe := LPKernelProbe on: machine.
	probe count: #( 'schedule' 'tcp_gso_segment' ).
	probe counts.
	probe at: 'tcp_gso_segment' do: [ :arguments | ... ].
	probe stopAt: 'tcp_gso_segment'.
	probe waitForStop: 10 seconds.
	probe stack. probe arguments. probe uint32At: address.
	probe proceed.
	probe replace: 'tcp_gso_segment' with: [ :skb :features | 0 ].
	probe remove.
	probe watchFrom: address to: end.

What I change takes effect at the next call of the function. A call that is already open goes on in the old code to its end. I change the class: machines of the same class are probed together. Functions that clang has inlined are not there to be probed.

Use me from a process above the machine's tasks (priority 70 does). At a stop the kernel stands still: it has one CPU, and the task that stopped waits in the function. Timers that come due are taken when it goes on.
"
Class {
	#name : 'LPKernelProbe',
	#superclass : 'Object',
	#instVars : [
		'machine',
		'originals',
		'counts',
		'arrived',
		'continue',
		'stopped',
		'arguments'
	],
	#category : 'LinuxPharo-Debugging',
	#package : 'LinuxPharo-Debugging'
}

{ #category : 'instance creation' }
LPKernelProbe class >> on: aMachine [

	^ self new setMachine: aMachine
]

{ #category : 'probing' }
LPKernelProbe >> at: aFunctionName do: aBlock [
	"Evaluate aBlock with the array of arguments before each call of the function, in the
	task that calls it. The block must not call the kernel."

	| selector original hidden |
	selector := self selectorOf: aFunctionName.
	self remove: aFunctionName.
	original := self kernelClass >> selector.
	hidden := ('probed_' , selector) asSymbol.
	"A copy, because calls that are open keep the original, and its name."
	self put: hidden method: (original copy
			 selector: hidden;
			 yourself).
	originals at: selector put: original.
	self install: selector calling: aBlock then: '	^ self ' , (self patternOf: hidden)
]

{ #category : 'stopping' }
LPKernelProbe >> arguments [
	"What the function was called with where the kernel stands now."

	^ arguments
]

{ #category : 'counting' }
LPKernelProbe >> count: functionNames [
	"Count the calls of each function from now on."

	functionNames do: [ :name |
		| cell |
		cell := Array with: 0.
		counts at: name put: cell.
		self at: name do: [ :ignored | cell at: 1 put: (cell at: 1) + 1 ] ]
]

{ #category : 'counting' }
LPKernelProbe >> counts [
	"The calls so far, by function."

	^ counts collect: [ :cell | cell at: 1 ]
]

{ #category : 'private' }
LPKernelProbe >> install: selector calling: aBlock then: lastLine [
	"The block is a literal of the new method, so one method serves one probe."

	| method |
	method := self kernelClass compiler compile: (self patternOf: selector) , '
	#theBlock value: { ' , (' . ' join: (self parametersOf: selector)) , ' }.
' , lastLine.
	1 to: method numLiterals do: [ :index |
		(method literalAt: index) == #theBlock ifTrue: [ method literalAt: index put: aBlock ] ].
	self put: selector method: method
]

{ #category : 'private' }
LPKernelProbe >> kernelClass [

	^ machine class
]

{ #category : 'private' }
LPKernelProbe >> parametersOf: selector [

	^ (1 to: selector numArgs) collect: [ :index | 'p' , index printString ]
]

{ #category : 'private' }
LPKernelProbe >> patternOf: selector [
	"fn_f:_: becomes fn_f: p1 _: p2"

	selector numArgs = 0 ifTrue: [ ^ selector asString ].
	^ ' ' join: ((selector keywords with: (self parametersOf: selector) collect: [ :keyword :parameter | keyword , ' ' , parameter ]))
]

{ #category : 'stopping' }
LPKernelProbe >> proceed [
	"Let the kernel go on from where it stands."

	stopped ifNil: [ ^ self ].
	stopped := arguments := nil.
	continue signal
]

{ #category : 'private' }
LPKernelProbe >> put: selector method: aMethod [
	"The kernel's class has no name, no package and no source, so nobody is told. What the
	VM remembers of the selector, in its caches and in machine code, is forgotten."

	self kernelClass addSelectorSilently: selector withMethod: aMethod.
	selector flushCache
]

{ #category : 'probing' }
LPKernelProbe >> remove [
	"Take out everything I put in."

	originals keys do: [ :selector | self restore: selector ].
	self proceed
]

{ #category : 'probing' }
LPKernelProbe >> remove: aFunctionName [

	self restore: (self selectorOf: aFunctionName)
]

{ #category : 'probing' }
LPKernelProbe >> replace: aFunctionName with: aBlock [
	"Run aBlock with the arguments of the function instead of the function. It answers what
	the function would: an integer, 0 for void. The block can send messages to the machine,
	fn_... among them, to call other functions of the kernel."

	| selector |
	selector := self selectorOf: aFunctionName.
	self remove: aFunctionName.
	aBlock numArgs = selector numArgs ifFalse: [ ^ self error: aFunctionName , ' takes ' , selector numArgs printString , ' arguments' ].
	originals at: selector put: self kernelClass >> selector.
	self install: selector answering: aBlock
]

{ #category : 'private' }
LPKernelProbe >> install: selector answering: aBlock [

	| method |
	method := self kernelClass compiler compile: (self patternOf: selector) , '
	^ #theBlock valueWithArguments: { ' , (' . ' join: (self parametersOf: selector)) , ' }'.
	1 to: method numLiterals do: [ :index |
		(method literalAt: index) == #theBlock ifTrue: [ method literalAt: index put: aBlock ] ].
	self put: selector method: method
]

{ #category : 'private' }
LPKernelProbe >> restore: selector [

	| original |
	original := originals removeKey: selector ifAbsent: [ ^ self ].
	self put: selector method: original.
	"The hidden copy stays when a call of it may be open: it costs nothing."
]

{ #category : 'private' }
LPKernelProbe >> selectorOf: aFunctionName [

	^ self kernelClass selectorsByName at: aFunctionName ifAbsent: [
		  self error: 'The kernel has no function ' , aFunctionName , '; clang may have inlined it' ]
]

{ #category : 'initialization' }
LPKernelProbe >> setMachine: aMachine [

	machine := aMachine.
	originals := Dictionary new.
	counts := Dictionary new.
	arrived := Semaphore new.
	continue := Semaphore new
]

{ #category : 'stopping' }
LPKernelProbe >> stack [
	"The C functions that are open where the kernel stands now, innermost first."

	^ stopped ifNil: [ #(  ) ] ifNotNil: [ machine cStackFrom: stopped ]
]

{ #category : 'stopping' }
LPKernelProbe >> stopAt: aFunctionName [
	"Stop the kernel at the next call of the function, once."

	self stopAt: aFunctionName when: [ :ignored | true ]
]

{ #category : 'stopping' }
LPKernelProbe >> stopAt: aFunctionName when: aBlock [
	"Stop the kernel at the next call for whose arguments aBlock answers true, once."

	| done |
	done := false.
	self at: aFunctionName do: [ :values |
		(done not and: [ aBlock value: values ]) ifTrue: [
			done := true.
			arguments := values.
			stopped := thisContext.
			arrived signal.
			continue wait ] ]
]

{ #category : 'inspecting' }
LPKernelProbe >> uint32At: anAddress [
	"The 32 bits at an address of the kernel's memory. A program's is another ByteArray:
	(machine userMemories at: handle) bytes."

	^ machine memory uint32AtOffset: anAddress
]

{ #category : 'inspecting' }
LPKernelProbe >> uint32At: anAddress put: anInteger [

	^ machine memory uint32AtOffset: anAddress put: anInteger
]

{ #category : 'stopping' }
LPKernelProbe >> waitForStop: aDuration [
	"Wait until the kernel has stopped; answer whether it did in that time."

	^ (arrived waitTimeoutMilliseconds: aDuration asMilliSeconds) not
]

{ #category : 'watching' }
LPKernelProbe >> watchFrom: anAddress to: anEndAddress [
	"Note who writes into the memory from anAddress up to anEndAddress, which is left out.
	Answer the object that notes it; its writes are the addresses with the C functions that
	were open. The functions that are open now keep the memory as they know it: a loop
	that runs already and reads the variable once is seen only after it ends."

	^ LPWatchedMemory on: machine from: anAddress to: anEndAddress
]
