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
	hypervisor := LPHypervisor on: LPStandInKernel.
	hypervisor agent: 'the agent' asByteArray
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
LPHypervisorTest >> testAskToStopIsHeardByACommand [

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

{ #category : 'helpers' }
LPHypervisorTest >> sleeper [

	| guest |
	guest := hypervisor create: 'sleeper'.
	guest command: #( 'sleep' ).
	guest start.
	^ guest
]

{ #category : 'tests' }
LPHypervisorTest >> testCommandNeedsTheAgent [

	| guest |
	hypervisor agent: nil.
	guest := hypervisor create: 'none'.
	guest command: #( 'true' ).
	self should: [ guest start ] raise: LPHypervisorError.
	hypervisor agent: 'something else' asByteArray.
	guest start.
	self assert: (guest waitTimeoutSeconds: 10) equals: 255.
	"What the kernel wrote is shown when the command did not start."
	self assert: guest output equals: 'Booting the stand-in' , String lf
]

{ #category : 'tests' }
LPHypervisorTest >> testCommandThatCannotBeStarted [

	| guest |
	guest := self ran: #( 'missing' ).
	self assert: guest exitCode equals: 127.
	self assert: guest startFailure equals: 'exec: "missing": executable file not found in $PATH'.
	self assert: guest output equals: ''
]

{ #category : 'tests' }
LPHypervisorTest >> testConsoleKeepsTheKernelApart [

	| console |
	console := LPGuestConsole new.
	console openForProgram.
	console nextPutAll: 'boot' , String lf from: #kernel.
	self assert: (console outputFrom: 0) value equals: ''.
	console programStarted.
	console nextPutAll: 'one' from: #output.
	console nextPutAll: 'noise' from: #kernel.
	console nextPutAll: 'two' from: #output.
	console nextPutAll: 'three' from: #error.
	self assert: (console piecesFrom: 0) value equals: {
			(#output -> 'one').
			(#output -> 'two').
			(#error -> 'three') }.
	self assert: (console piecesFrom: 6) value first equals: #output -> 'ne'.
	self assert: console contents equals: 'boot' , String lf , 'onenoisetwothree'.
	console close.
	console openForProgram.
	console nextPutAll: 'why it failed' from: #kernel.
	self assert: (console outputFrom: 0) value equals: 'onetwothree'.
	console close.
	self assert: (console outputFrom: 0) value equals: 'onetwothreewhy it failed'
]

{ #category : 'tests' }
LPHypervisorTest >> testFramesInPieces [

	| guest link bytes |
	guest := hypervisor create: 'pieces'.
	link := LPAgentLink on: guest.
	bytes := ('kernel' asByteArray , (LPAgentLink frame: $O number: 9 contents: 'lost' asByteArray) , 'again' asByteArray) asString.
	bytes do: [ :each | link nextPutAll: each asString ].
	link nextPutAll: bytes.
	self assert: guest console contents equals: 'kernelagainkernelagain'
]

{ #category : 'tests' }
LPHypervisorTest >> testInputOfACommand [

	| guest |
	guest := hypervisor create: 'reader'.
	guest command: #( 'cat' ).
	guest process
		takesInput: true;
		type: 'before the start, '.
	guest start.
	guest type: 'and after it'.
	guest process closeInput.
	self assert: (guest waitTimeoutSeconds: 10) equals: 0.
	self assert: guest output equals: 'before the start, and after it'
]

{ #category : 'tests' }
LPHypervisorTest >> testMoreInputThanFits [

	| guest process text |
	guest := self sleeper.
	text := String new: 100000 streamContents: [ :stream | 1 to: 100000 do: [ :index | stream nextPut: (Character value: index \\ 251) ] ].
	process := guest newProcess: #( 'cat' ).
	process
		takesInput: true;
		start;
		type: text asByteArray;
		waitForRoom;
		closeInput.
	self assert: (process waitTimeoutSeconds: 20) equals: 0.
	self assert: process console contents equals: text
]

{ #category : 'tests' }
LPHypervisorTest >> testProgramsNextToTheCommand [

	| guest one two |
	guest := self sleeper.
	guest environment: #( 'A=1' 'B=2' ).
	one := guest newProcess: #( 'env' ).
	one
		environment: #( 'B=3' 'A' 'C=it''s "so"' );
		start.
	self assert: (one waitTimeoutSeconds: 10) equals: 0.
	self assert: one console contents lines equals: #( 'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' 'HOSTNAME=sleeper' 'B=3' 'C=it''s "so"' ).
	one := guest newProcess: #( 'fail' 'no' ).
	two := guest newProcess: #( 'exit' '4' ).
	one start.
	two start.
	self assert: (one waitTimeoutSeconds: 10) equals: 0.
	self assert: (two waitTimeoutSeconds: 10) equals: 4.
	self assert: (one console piecesFrom: 0) value equals: { (#error -> ('no' , String lf)) }.
	one := guest newProcess: #( 'missing' ).
	one start.
	self assert: (one waitTimeoutSeconds: 10) equals: 127.
	self assert: one failure equals: 'exec: "missing": executable file not found in $PATH'.
	self assert: guest output equals: ''.
	self assert: guest isRunning
]

{ #category : 'tests' }
LPHypervisorTest >> testProgramsEndWithTheMachine [

	| guest process |
	guest := self sleeper.
	process := guest newProcess: #( 'sleep' ).
	process start.
	self assert: (process waitTimeoutSeconds: 0.2) isNil.
	process signal: 2.
	self assert: (process waitTimeoutSeconds: 10) equals: 130.
	process := guest newProcess: #( 'sleep' ).
	process start.
	guest kill.
	self assert: (process waitTimeoutSeconds: 10) equals: 137.
	self should: [ (guest newProcess: #( 'true' )) start ] raise: LPHypervisorError
]

{ #category : 'tests' }
LPHypervisorTest >> testTerminalChangesItsSize [

	| process |
	process := self sleeper newProcess: #( 'size' ).
	process
		terminal: true;
		start.
	self assert: (process waitTimeoutSeconds: 0.2) isNil.
	process rows: 50 columns: 300.
	self assert: (process waitTimeoutSeconds: 10) equals: 0.
	self assert: process console contents equals: '50 300' , String lf
]

{ #category : 'tests' }
LPHypervisorTest >> testConsoleForgets [

	| console |
	console := LPGuestConsole new.
	console nextPutAll: (String new: 100000 withAll: $a) from: #output.
	console nextPutAll: 'bc' from: #error.
	console forgetUpTo: 100001.
	self assert: console position equals: 100002.
	self assert: (console piecesFrom: 0) value equals: { (#error -> 'c') }.
	console nextPutAll: 'def' from: #output.
	self assert: (console outputFrom: 100002) value equals: 'def'.
	self assert: (console waitFor: 'ef' after: 100001 timeoutSeconds: 1) equals: 'cdef'.
	console forgetsAll.
	console nextPutAll: 'g' from: #output.
	self assert: console position equals: 100005
]

{ #category : 'tests' }
LPHypervisorTest >> testVolumesAreMountedFirst [

	| guest |
	guest := hypervisor create: 'volumes'.
	guest command: #( 'echo' 'run' ).
	#( nil 'no room' ) do: [ :failure |
		| served |
		served := LPStandInVolumeServer new.
		served failure: failure.
		guest addVolume: (LPGuestVolume server: [ served ] target: '/v').
		guest start.
		self assert: guest waitStarted equals: (failure ifNotNil: [ 'mounting /v: no room' ]).
		self assert: (guest waitTimeoutSeconds: 10) notNil.
		self assert: served isClosed.
		self assert: guest output equals: 'run' , String lf ].
	self assert: guest startFailure equals: 'mounting /v: no room'
]
