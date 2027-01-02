"
The hypervisor, with machines that stand in for a kernel (LPStandInKernel).
"
Class {
	#name : 'LPHypervisorTest',
	#superclass : 'TestCase',
	#instVars : [
		'hypervisor'
	],
	#category : 'LinuxPharo-Hypervisor-Tests',
	#package : 'LinuxPharo-Hypervisor-Tests'
}

{ #category : 'helpers' }
LPHypervisorTest >> ask: aGuest to: aLine [
	"Type aLine and answer what the console shows up to the next prompt, or nil."

	| position |
	position := aGuest console position.
	aGuest type: aLine , String lf.
	^ aGuest console waitFor: '# ' after: position timeoutSeconds: 10
]

{ #category : 'helpers' }
LPHypervisorTest >> booted: aName [

	| guest |
	guest := hypervisor create: aName.
	guest start.
	self assert: (guest console waitFor: '# ' after: 0 timeoutSeconds: 10) notNil.
	^ guest
]

{ #category : 'helpers' }
LPHypervisorTest >> ran: aCommand [

	| guest |
	guest := hypervisor create: 'command'.
	guest command: aCommand.
	guest start.
	self assert: (guest waitTimeoutSeconds: 10) notNil.
	^ guest
]

{ #category : 'running' }
LPHypervisorTest >> setUp [

	super setUp.
	hypervisor := LPHypervisor on: LPStandInKernel
]

{ #category : 'running' }
LPHypervisorTest >> tearDown [

	hypervisor guests do: [ :each |
		each kill.
		each remove ].
	super tearDown
]

{ #category : 'tests' }
LPHypervisorTest >> testAnnouncesEveryChange [

	| states guest |
	states := OrderedCollection new.
	hypervisor announcer when: LPGuestChanged do: [ :change | states add: change state ] for: self.
	guest := self ran: #( 'exit' '0' ).
	guest remove.
	self assert: states asArray equals: #( #created #running #exited #removed )
]

{ #category : 'tests' }
LPHypervisorTest >> testAnnouncedEndCanBeWaitedFor [

	| code done |
	done := Semaphore new.
	hypervisor announcer when: LPGuestChanged do: [ :change |
		change state == #exited ifTrue: [
			code := change guest wait.
			done signal ] ] for: self.
	self ran: #( 'exit' '5' ).
	self deny: (done waitTimeoutSeconds: 10).
	self assert: code equals: 5
]

{ #category : 'tests' }
LPHypervisorTest >> testAskToStopThenCutWhenThereIsNoAnswer [

	| guest |
	guest := self booted: 'deaf'.
	guest type: 'hang' , String lf.
	self assert: (guest stopTimeoutSeconds: 1) equals: 137.
	self assert: guest state equals: #exited
]

{ #category : 'tests' }
LPHypervisorTest >> testAskToStopIsHeardByAShell [

	| guest |
	guest := self booted: 'shell'.
	self assert: (guest stopTimeoutSeconds: 10) equals: 0
]

{ #category : 'tests' }
LPHypervisorTest >> testAskToStopIsHeardByTheScriptOfACommand [

	| guest |
	guest := hypervisor create: 'sleeper'.
	guest command: #( 'sleep' ).
	guest start.
	self assert: (guest waitTimeoutSeconds: 0.2) isNil.
	self assert: (guest stopTimeoutSeconds: 10) equals: 143
]

{ #category : 'tests' }
LPHypervisorTest >> testCommandWordsArriveAsTheyAre [

	| guest |
	guest := self ran: #( 'echo' 'it''s "two words" $HOME;' ).
	self assert: guest output equals: 'it''s "two words" $HOME;' , String lf.
	self assert: guest exitCode equals: 0
]

{ #category : 'tests' }
LPHypervisorTest >> testConsoleHidesWhatComesBeforeTheLine [

	| console |
	console := LPGuestConsole new.
	console openHidingUpTo: 'go'.
	console nextPutAll: 'boot' , String lf , 'g'.
	self assert: (console outputFrom: 0) value equals: ''.
	console nextPutAll: 'o' , String lf , 'one'.
	self assert: (console outputFrom: 0) value equals: 'one'.
	console close.
	console openHidingUpTo: 'go'.
	console nextPutAll: 'again' , String lf , 'go' , String lf , 'two'.
	self assert: (console outputFrom: 0) value equals: 'onetwo'.
	console close.
	console openHidingUpTo: 'go'.
	console nextPutAll: 'why it failed'.
	console close.
	self assert: (console outputFrom: 0) value equals: 'onetwowhy it failed'
]

{ #category : 'tests' }
LPHypervisorTest >> testScriptSetsTheEnvironment [

	| guest script |
	guest := hypervisor create: 'env'.
	guest
		command: #( 'true' );
		environment: #( 'A=it''s $here' 'B' 'no.name=1' 'E=' ).
	script := guest script.
	self assert: (script includesSubstring: 'export A=''it''\''''s $here''') description: script.
	self assert: (script includesSubstring: 'unset B' , String lf).
	self assert: (script includesSubstring: 'export E=''''').
	self deny: (script includesSubstring: 'no.name')
]

{ #category : 'tests' }
LPHypervisorTest >> testSignalPattern [
	"SigCgt is a mask in hexadecimal: SIGTERM (15) is bit 14."

	| guest |
	guest := hypervisor create: 'sig'.
	self assert: (guest patternForSignal: 15) equals: '^SigCgt:.*[4567cdef]...$'.
	self assert: (guest patternForSignal: 2) equals: '^SigCgt:.*[2367abef]$'
]

{ #category : 'tests' }
LPHypervisorTest >> testCpioArchive [

	| bytes position names |
	bytes := LPCpioArchive new
		         addDirectory: 'dev';
		         addCharacterDevice: 'dev/null' major: 1 minor: 3;
		         addExecutable: 'run' contents: 'abcde' asByteArray;
		         contents.
	position := 0.
	names := OrderedCollection new.
	[ position < bytes size ] whileTrue: [
		| field nameSize fileSize |
		field := [ :index |
			         Integer readFrom: (bytes copyFrom: position + 7 + (index * 8) to: position + 14 + (index * 8)) asString base: 16 ].
		self assert: (bytes copyFrom: position + 1 to: position + 6) asString equals: '070701'.
		fileSize := field value: 6.
		nameSize := field value: 11.
		names add: (bytes copyFrom: position + 111 to: position + 109 + nameSize) asString.
		position := position + 110 + nameSize + 3 // 4 * 4.
		position := position + fileSize + 3 // 4 * 4 ].
	self assert: names asArray equals: #( 'dev' 'dev/null' 'run' 'TRAILER!!!' ).
	self assert: position equals: bytes size
]

{ #category : 'tests' }
LPHypervisorTest >> testCreateListAndRemove [

	| one two |
	one := hypervisor create: 'one'.
	two := hypervisor create: 'two'.
	self assert: hypervisor guests equals: { one. two }.
	self assert: (hypervisor guestNamed: 'two') equals: two.
	self assert: one state equals: #created.
	self should: [ hypervisor create: 'one' ] raise: LPHypervisorError.
	one remove.
	self assert: hypervisor guests equals: { two }.
	self assert: one state equals: #removed.
	self should: [ hypervisor guestNamed: 'one' ] raise: LPHypervisorError.
	self should: [ one start ] raise: LPHypervisorError
]

{ #category : 'tests' }
LPHypervisorTest >> testExitCodeOfTheFirstProgram [

	| guest |
	guest := self ran: #( 'exit' '7' ).
	self assert: guest exitCode equals: 7.
	self assert: guest state equals: #exited.
	self assert: guest failure isNil.
	self assert: guest finishedAt >= guest startedAt
]

{ #category : 'tests' }
LPHypervisorTest >> testKernelPanicIsAFailure [

	| guest |
	guest := self booted: 'broken'.
	guest type: 'crash' , String lf.
	self assert: (guest waitTimeoutSeconds: 10) equals: 255.
	self assert: guest failure messageText equals: 'VFS: Unable to mount root fs'
]

{ #category : 'tests' }
LPHypervisorTest >> testNetwork [

	| switch guest |
	switch := LPStandInSwitch new.
	guest := hypervisor create: 'wired'.
	guest network: switch.
	self assert: (guest commandLine includesSubstring: ' ip=10.0.0.1:::255.255.0.0:wired:eth0:off').
	guest start.
	self assert: (switch devices at: 'wired') hardwareAddress equals: #[ 2 0 0 0 0 1 ].
	self assert: switch disconnected isEmpty.
	guest kill.
	self assert: switch disconnected asArray equals: #( 'wired' )
]

{ #category : 'tests' }
LPHypervisorTest >> testPoweroff [

	| guest |
	guest := self booted: 'off'.
	guest type: 'poweroff' , String lf.
	self assert: (guest waitTimeoutSeconds: 10) equals: 0
]

{ #category : 'tests' }
LPHypervisorTest >> testRefusesWhatTheStateDoesNotAllow [

	| guest |
	guest := self booted: 'busy'.
	self should: [ guest start ] raise: LPHypervisorError.
	self should: [ guest remove ] raise: LPHypervisorError.
	guest kill.
	self should: [ guest type: 'echo' ] raise: LPHypervisorError.
	self assert: guest kill equals: 137
]

{ #category : 'tests' }
LPHypervisorTest >> testSpinningGuestsDoNotSilenceTheOthers [
	"Two guests compute without end. Their tasks are below me, so I go on, and they take
	turns with the others: a guest that is started after them gets to run, and one that
	was there answers."

	| spinners other late |
	spinners := #( 'spin1' 'spin2' ) collect: [ :each | self booted: each ].
	other := self booted: 'other'.
	spinners do: [ :each | each type: 'spin' , String lf ].
	20 timesRepeat: [ self assert: (self ask: other to: 'echo here') equals: 'here' , String lf , '# ' ].
	late := (1 to: 20) collect: [ :index |
		        | guest |
		        guest := hypervisor create: 'late' , index printString.
		        guest command: #( 'exit' '0' ).
		        guest start.
		        guest ].
	late do: [ :each | self assert: (each waitTimeoutSeconds: 10) equals: 0 ].
	self assert: (spinners allSatisfy: [ :each | each isRunning ]).
	spinners do: [ :each | self assert: each kill equals: 137 ]
]

{ #category : 'tests' }
LPHypervisorTest >> testStartAgainKeepsTheConsole [

	| guest |
	guest := self ran: #( 'echo' 'again' ).
	guest start.
	self assert: (guest waitTimeoutSeconds: 10) equals: 0.
	self assert: guest output equals: 'again' , String lf , 'again' , String lf
]

{ #category : 'tests' }
LPHypervisorTest >> testTenGuestsAnswerAndStayWhenThreeStop [

	| guests |
	guests := (1 to: 10) collect: [ :index | self booted: 'guest' , index printString ].
	guests do: [ :each | self assert: (self ask: each to: 'echo ' , each name) equals: each name , String lf , '# ' ].
	(guests first: 3) do: [ :each | self assert: each stop equals: 0 ].
	(guests allButFirst: 3) do: [ :each | self assert: (self ask: each to: 'echo ' , each name) equals: each name , String lf , '# ' ].
	self assert: (hypervisor guests count: [ :each | each isRunning ]) equals: 7
]
