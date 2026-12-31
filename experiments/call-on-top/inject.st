"Put a call on top of a process that was preempted in a JIT-compiled loop, and see
that the loop's results stay right. This is how an interrupt is to reach a program that
makes no system call (docs/design/kernel-port.md, What a shell needs next).

	pharo --headless Pharo.image --no-default-preferences st experiments/call-on-top/inject.st

The worker computes the same sum again and again for 6 seconds and counts the wrong
ones. The device, a process above it, puts LPInjectProbe>>interrupted on top of the
worker whenever its Delay of 1 ms ends. Prints one line: rounds of the worker, wrong
sums, calls put on top, calls that ran, and how deep they nested."
| probe worker device rounds bad expected done stats |
(Object << #LPInjectProbe) slots: { #hits. #depth. #maxDepth }; package: 'LPInjectProbe'; install.
(Smalltalk at: #LPInjectProbe) compile: 'initialize
	hits := 0. depth := 0. maxDepth := 0'.
(Smalltalk at: #LPInjectProbe) compile: 'hits
	^ hits'.
(Smalltalk at: #LPInjectProbe) compile: 'maxDepth
	^ maxDepth'.
(Smalltalk at: #LPInjectProbe) compile: 'checksum: n
	| acc |
	acc := 7.
	1 to: n do: [ :i | acc := (acc * 31 + i) bitAnd: 16rFFFFFF ].
	^ acc'.
(Smalltalk at: #LPInjectProbe) compile: 'interrupted
	"Runs on top of the active process, between two of its instructions. Must not return to its sender in the normal way: the sender expects no value."
	| me original work |
	original := thisContext sender.
	depth := depth + 1.
	maxDepth := maxDepth max: depth.
	hits := hits + 1.
	work := self checksum: 50.
	depth := depth - 1.
	me := Processor activeProcess.
	[ me suspend.
	me suspendedContext: original.
	me resume ] forkAt: Processor activePriority + 1.
	self error: ''not reached'''.
(Smalltalk at: #LPInjectProbe) compile: 'injectInto: aProcess
	"From a process above aProcess, which is therefore preempted or waiting. Only a preempted one is touched."
	| context |
	aProcess isTerminated ifTrue: [ ^ false ].
	aProcess suspendingList == (Processor waitingProcessesAt: aProcess priority) ifFalse: [ ^ false ].
	aProcess suspend.
	context := Context sender: aProcess suspendedContext receiver: self method: self class >> #interrupted arguments: #().
	aProcess suspendedContext: context.
	aProcess resume.
	^ true'.
probe := (Smalltalk at: #LPInjectProbe) new.
expected := probe checksum: 20000.
rounds := 0. bad := 0. done := Semaphore new.
worker := [ | end |
	end := Time millisecondClockValue + 6000.
	[ Time millisecondClockValue < end ] whileTrue: [
		(probe checksum: 20000) = expected ifFalse: [ bad := bad + 1 ].
		rounds := rounds + 1 ].
	done signal ] forkAt: 30.
stats := 0.
device := [ [ (Delay forMilliseconds: 1) wait. (probe injectInto: worker) ifTrue: [ stats := stats + 1 ] ] repeat ] forkAt: 50.
(done waitTimeoutSeconds: 12) ifTrue: [
	Stdio stdout nextPutAll: 'TIMEOUT worker terminated='; print: worker isTerminated; nextPutAll: ' suspended='; print: worker isSuspended; nextPutAll: ' list='; print: worker suspendingList class; nextPutAll: ' ctx='; print: worker suspendedContext; lf.
	worker suspendedContext ifNotNil: [ :c | (c stack first: (10 min: c stack size)) do: [ :each | Stdio stdout nextPutAll: '   '; print: each; lf ] ].
	Stdio stdout flush ].
device terminate.
Stdio stdout nextPutAll: 'INJECT rounds='; print: rounds; nextPutAll: ' bad='; print: bad; nextPutAll: ' injected='; print: stats; nextPutAll: ' hits='; print: probe hits; nextPutAll: ' maxDepth='; print: probe maxDepth; lf; flush.
Smalltalk exit: 0
!
