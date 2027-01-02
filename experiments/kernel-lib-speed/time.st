"The calls of checks/kernel-lib, timed on the translation, driver by driver: translate the bitcode named by
 LLVM2PHARO_BITCODE and make the calls listed in LLVM2PHARO_EXPECTED, twelve passes, the first left out.
 Prints 'us <name> <best microseconds for its calls of one pass>' and 'us total <sum>', the same lines as
 time.mjs prints for the WebAssembly build. Read after load.st and checks/kernel-lib/load-machine.st."
| out environment compiler machine calls names best total |
out := Stdio stdout.
environment := OSEnvironment current.
compiler := L2PModuleCompiler new.
machine := (compiler compile: (L2PBitcodeReader readFile: (environment at: 'LLVM2PHARO_BITCODE'))) new.
calls := OrderedDictionary new.
(environment at: 'LLVM2PHARO_EXPECTED') asFileReference contents lines do: [ :line | | words |
	words := line substrings.
	words size > 1 ifTrue: [
		(calls at: words first ifAbsentPut: [ OrderedCollection new ])
			add: ((words copyFrom: 2 to: words size - 1) collect: [ :each | each asInteger ]) ] ].
best := Dictionary new.
1 to: 12 do: [ :pass |
	calls keysAndValuesDo: [ :name :list | | start us |
		start := Time microsecondClockValue.
		list do: [ :arguments | [ machine call: name withArguments: arguments ] on: Error do: [ :error | nil ] ].
		us := Time microsecondClockValue - start.
		pass > 1 ifTrue: [ best at: name put: ((best at: name ifAbsent: [ us ]) min: us) ] ] ].
total := 0.
calls keysDo: [ :name | total := total + (best at: name). out nextPutAll: 'us ' , name , ' ' , (best at: name) printString; lf ].
out nextPutAll: 'us total ' , total printString; lf; flush.
Smalltalk exit: 0
!
