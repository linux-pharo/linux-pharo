"
I am a program in a guest, with an input and an output of its own: the command of the guest, or another one that is started next to it while it runs.

	process := guest newProcess: #( 'sh' ).
	process terminal: true; takesInput: true; rows: 24 columns: 80.
	process start.
	process type: 'echo hello' , String lf.
	process console waitFor: 'hello' after: 0 timeoutSeconds: 10.
	process type: 'exit 3' , String lf.
	process wait.                     ""3""

User. It runs as root, or as user: says. What HOME is comes from /etc/passwd unless a variable says it.

State. state is #created, #running after start, and #exited at the end. Then exitCode is what it exited with, or 128 plus the number of the signal that ended it; 137 when the machine ended first; 127 or 126 when it could not be started, and failure then says why. waitStarted waits until it is clear whether it could.

Tasks. task: makes me one of the things that the agent does itself (tools/machines/tasks.h) instead of a program of the guest: the command is then its arguments.

Output. console holds what it has written, its standard output and its standard error each marked as such (LPGuestConsole). On a terminal there is no difference between the two.

Input. Without takesInput: the program has nothing to read. type: gives it characters and closeInput ends them. They wait in me until the program has taken what came before; waitForRoom lets somebody who has much to type wait too.

Terminal. With terminal: the program has one, with the line discipline of the kernel: it echoes, it edits lines, and Ctrl-C on it is a signal. rows:columns: is its size, also while the program runs.

Environment. The program gets the environment of the command of the guest (see fullEnvironment), over which environment: puts its own variables.
"
Class {
	#name : 'LPGuestProcess',
	#superclass : 'Object',
	#instVars : [
		'guest',
		'command',
		'environment',
		'directory',
		'user',
		'task',
		'listener',
		'terminal',
		'takesInput',
		'rows',
		'columns',
		'console',
		'link',
		'number',
		'state',
		'exitCode',
		'failure',
		'ended',
		'started',
		'waiting',
		'room',
		'inputClosed',
		'inputRoom',
		'lock'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'accessing' }
LPGuestProcess class >> inputLimit [
	"How many bytes of input may be under way to a program: INPUT_ROOM of the agent."

	^ 16384
]

{ #category : 'instance creation' }
LPGuestProcess class >> on: aGuest command: anArrayOfStrings [

	^ self new setGuest: aGuest command: anArrayOfStrings
]

{ #category : 'input' }
LPGuestProcess >> closeInput [
	"Nothing more is typed: the program reads the end of its input after what is waiting. A
	terminal has no such end."

	lock critical: [ inputClosed ifFalse: [ inputClosed := #wanted ] ].
	self sendInput
]

{ #category : 'accessing' }
LPGuestProcess >> command [

	^ command
]

{ #category : 'accessing' }
LPGuestProcess >> console [

	^ console
]

{ #category : 'accessing' }
LPGuestProcess >> console: aGuestConsole [

	console := aGuestConsole
]

{ #category : 'copying' }
LPGuestProcess >> copyToStart [
	"One like me that has not been started."

	^ (self class on: guest command: command)
		  environment: environment;
		  directory: directory;
		  user: user;
		  terminal: terminal;
		  takesInput: takesInput;
		  rows: rows columns: columns;
		  yourself
]

{ #category : 'accessing' }
LPGuestProcess >> directory [

	^ directory ifNil: [ '/' ]
]

{ #category : 'accessing' }
LPGuestProcess >> directory: aString [
	"The working directory. For the command of a guest it is made when it is not there."

	directory := aString
]

{ #category : 'private' }
LPGuestProcess >> ended: aCode [

	state == #exited ifTrue: [ ^ self ].
	exitCode := aCode.
	state := #exited.
	console == guest console ifFalse: [ console close ].
	started signal.
	room signal.
	ended signal
]

{ #category : 'accessing' }
LPGuestProcess >> environment [

	^ environment
]

{ #category : 'accessing' }
LPGuestProcess >> environment: aCollectionOfStrings [
	"Variables on top of those that every program of the guest has, each as NAME=VALUE, or as
	NAME alone to take one away."

	environment := aCollectionOfStrings asArray
]

{ #category : 'accessing' }
LPGuestProcess >> exitCode [
	"nil until the program has ended."

	^ exitCode
]

{ #category : 'private' }
LPGuestProcess >> failedAt: aCharacter reason: anInteger [
	"The agent could not start the program. Say why as Docker does."

	| reason |
	reason := (Dictionary newFrom: {
				     (2 -> 'no such file or directory').
				     (7 -> 'argument list too long').
				     (8 -> 'exec format error').
				     (12 -> 'cannot allocate memory').
				     (13 -> 'permission denied').
				     (20 -> 'not a directory') }) at: anInteger ifAbsent: [ 'error ' , anInteger printString ].
	failure := aCharacter caseOf: {
			           ([ $u ] -> [ 'unable to find user ' , (self user copyUpTo: $:) , ': no matching entries in passwd file' ]).
			           ([ $g ] -> [ 'unable to find group ' , (self user copyAfter: $:) , ': no matching entries in group file' ]).
			           ([ $d ] -> [ 'chdir to cwd ("' , self directory , '") set in config.json failed: ' , reason ]).
			           ([ $i ] -> [ 'exec: "' , command first , '": is a directory: ' , reason ]).
			           ([ $x ] -> [
				            'exec: "' , command first , '": '
				            , ((command first includes: $/)
						             ifTrue: [ (anInteger = 2 ifTrue: [ 'stat ' , command first , ': ' ] ifFalse: [ '' ]) , reason ]
						             ifFalse: [ anInteger = 2 ifTrue: [ 'executable file not found in $PATH' ] ifFalse: [ reason ] ]) ]) }
		           otherwise: [ 'no terminal, pipe or process for it: ' , reason ].
	self ended: (anInteger = 2 ifTrue: [ 127 ] ifFalse: [ 126 ])
]

{ #category : 'accessing' }
LPGuestProcess >> failure [
	"Why the program could not be started, or nil."

	^ failure
]

{ #category : 'private' }
LPGuestProcess >> failed: aString [
	"I was not started, for a reason that came before me."

	failure := aString.
	self ended: 126
]

{ #category : 'accessing' }
LPGuestProcess >> fullEnvironment [
	"What the program gets: the path to the programs, the name of the machine and, on a
	terminal, TERM; then the variables of the guest and my own, each in the place of an
	earlier one of the same name. The agent adds a HOME when none of them is that."

	| variables add |
	variables := OrderedDictionary new.
	add := [ :each |
		       | name |
		       name := each copyUpTo: $=.
		       name size = each size
			       ifTrue: [ variables removeKey: name ifAbsent: [  ] ]
			       ifFalse: [ variables at: name put: each ] ].
	add value: 'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'.
	add value: 'HOSTNAME=' , guest hostname.
	terminal ifTrue: [ add value: 'TERM=xterm' ].
	guest environment do: add.
	environment do: add.
	^ variables values asArray
]

{ #category : 'accessing' }
LPGuestProcess >> guest [

	^ guest
]

{ #category : 'testing' }
LPGuestProcess >> hasEnded [

	^ state == #exited
]

{ #category : 'private' }
LPGuestProcess >> hasStarted [

	started signal
]

{ #category : 'initialization' }
LPGuestProcess >> initialize [

	super initialize.
	console := LPGuestConsole new.
	environment := #(  ).
	terminal := takesInput := false.
	rows := 24.
	columns := 80.
	state := #created.
	ended := Semaphore new.
	started := Semaphore new.
	room := Semaphore new.
	waiting := #[  ].
	inputClosed := false.
	inputRoom := self class inputLimit.
	lock := Semaphore forMutualExclusion
]

{ #category : 'private' }
LPGuestProcess >> inputTaken: aNumber [
	"The program has taken so many more bytes."

	lock critical: [ inputRoom := inputRoom + aNumber ].
	self sendInput.
	room signal
]

{ #category : 'testing' }
LPGuestProcess >> isRunning [

	^ state == #running
]

{ #category : 'private' }
LPGuestProcess >> listener [

	^ listener
]

{ #category : 'private' }
LPGuestProcess >> listener: anLPGuestSocket [
	"Instead of a program I am the socket at the path that is my command."

	listener := anLPGuestSocket
]

{ #category : 'private' }
LPGuestProcess >> connectedTo: aLink number: anInteger [
	"I am a connection that a program of the guest has made."

	link := aLink.
	number := anInteger.
	takesInput := true.
	state := #running.
	started signal
]

{ #category : 'private' }
LPGuestProcess >> number [

	^ number
]

{ #category : 'private' }
LPGuestProcess >> number: anInteger [

	number := anInteger
]

{ #category : 'printing' }
LPGuestProcess >> printOn: aStream [

	super printOn: aStream.
	aStream << ' ' << (' ' join: command) << ' ' << state
]

{ #category : 'private' }
LPGuestProcess >> request [
	"What the agent is told of me: struct run of agent.c, then the strings."

	^ ByteArray streamContents: [ :stream |
		  stream
			  nextPut: (terminal ifTrue: [ 1 ] ifFalse: [ 0 ]);
			  nextPut: (takesInput ifTrue: [ 1 ] ifFalse: [ 0 ]);
			  nextPut: (task ifNil: [ 0 ] ifNotNil: [ task asInteger ]);
			  nextPut: 0;
			  nextPutAll: (self twoBytes: rows);
			  nextPutAll: (self twoBytes: columns);
			  nextPutAll: (self twoBytes: command size).
		  { self directory. self user } , command , self fullEnvironment do: [ :each |
			  stream
				  nextPutAll: each utf8Encoded;
				  nextPut: 0 ] ]
]

{ #category : 'accessing' }
LPGuestProcess >> rows: aNumber columns: anotherNumber [
	"The size of the terminal. The program hears of a change (SIGWINCH)."

	rows := aNumber.
	columns := anotherNumber.
	(self isRunning and: [ terminal ]) ifTrue: [
		link send: $W for: self contents: (self twoBytes: rows) , (self twoBytes: columns) ]
]

{ #category : 'private' }
LPGuestProcess >> sendInput [
	"Send as much of what is waiting as the agent has room for."

	self isRunning ifFalse: [ ^ self ].
	lock critical: [
		| count |
		[ (count := (waiting size min: inputRoom) min: 4096) > 0 ] whileTrue: [
			link send: $I for: self contents: (waiting first: count).
			inputRoom := inputRoom - count.
			waiting := waiting allButFirst: count ].
		(inputClosed == #wanted and: [ waiting isEmpty ]) ifTrue: [
			link send: $I for: self contents: #[  ].
			inputClosed := true ] ]
]

{ #category : 'private' }
LPGuestProcess >> setGuest: aGuest command: anArrayOfStrings [

	guest := aGuest.
	command := anArrayOfStrings asArray
]

{ #category : 'running' }
LPGuestProcess >> signal: aNumber [
	"Send the program this signal. The command of a guest gets only those that it handles."

	self isRunning ifTrue: [ link send: $K for: self contents: (ByteArray with: aNumber) ]
]

{ #category : 'running' }
LPGuestProcess >> start [
	"Start the program in the guest, which runs, and return at once."

	guest startProcess: self
]

{ #category : 'private' }
LPGuestProcess >> startOver: aLink [

	link := aLink.
	state := #running.
	link start: self.
	self sendInput
]

{ #category : 'accessing' }
LPGuestProcess >> state [

	^ state
]

{ #category : 'accessing' }
LPGuestProcess >> takesInput [

	^ takesInput
]

{ #category : 'accessing' }
LPGuestProcess >> takesInput: aBoolean [

	takesInput := aBoolean
]

{ #category : 'accessing' }
LPGuestProcess >> terminal [

	^ terminal
]

{ #category : 'accessing' }
LPGuestProcess >> terminal: aBoolean [

	terminal := aBoolean
]

{ #category : 'private' }
LPGuestProcess >> task: aCharacter [
	"Which task of the agent I am."

	task := aCharacter
]

{ #category : 'private' }
LPGuestProcess >> twoBytes: aNumber [

	^ ByteArray with: (aNumber bitAnd: 255) with: ((aNumber bitShift: -8) bitAnd: 255)
]

{ #category : 'input' }
LPGuestProcess >> type: aStringOrBytes [
	"Give the program these characters, in UTF-8, or these bytes to read. Also before it is
	started. They are lost when it takes no input."

	| bytes |
	bytes := aStringOrBytes isString ifTrue: [ aStringOrBytes utf8Encoded ] ifFalse: [ aStringOrBytes asByteArray ].
	(takesInput and: [ self hasEnded not ]) ifFalse: [ ^ self ].
	lock critical: [ waiting := waiting , bytes ].
	self sendInput
]

{ #category : 'running' }
LPGuestProcess >> wait [
	"Wait until the program has ended and answer its exit code."

	ended wait.
	ended signal.
	^ exitCode
]

{ #category : 'input' }
LPGuestProcess >> waitForRoom [
	"Wait until little of the input is waiting here, or the program has ended."

	[ self hasEnded or: [ waiting size < self class inputLimit ] ] whileFalse: [ room waitTimeoutMilliseconds: 100 ]
]

{ #category : 'running' }
LPGuestProcess >> waitTimeoutSeconds: aNumber [
	"wait, for no longer than aNumber seconds. nil when the program is still running then."

	(ended waitTimeoutMilliseconds: (aNumber * 1000) asInteger) ifTrue: [ ^ nil ].
	ended signal.
	^ exitCode
]

{ #category : 'accessing' }
LPGuestProcess >> user [

	^ user ifNil: [ '' ]
]

{ #category : 'accessing' }
LPGuestProcess >> user: aString [
	"A user or user:group, each a name that the guest knows or a number. Empty for root."

	user := aString
]

{ #category : 'running' }
LPGuestProcess >> waitStarted [
	"Wait until the program has been started, or could not be. Answer failure."

	started wait.
	started signal.
	^ failure
]
