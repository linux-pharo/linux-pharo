"
I am what the Docker server keeps for one guest: its id, the request that made it, the ports that lead to it, and what the API says about it. The guest does the work.
"
Class {
	#name : 'LPDockerContainer',
	#superclass : 'Object',
	#instVars : [
		'guest',
		'id',
		'image',
		'command',
		'entrypoint',
		'arguments',
		'environment',
		'hostname',
		'autoRemove',
		'tty',
		'opensInput',
		'closesInput',
		'directory',
		'portBindings',
		'stopTimeout',
		'forwards',
		'restarting',
		'binds',
		'mounts',
		'devices',
		'startFailure'
	],
	#category : 'LinuxPharo-Docker',
	#package : 'LinuxPharo-Docker'
}

{ #category : 'instance creation' }
LPDockerContainer class >> defaultPath [

	^ '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
]

{ #category : 'private' }
LPDockerContainer class >> size: anArrayOrNil of: aGuestProcess [
	"ConsoleSize of a request: rows and columns, zeros when the client does not know."

	(anArrayOrNil isNil or: [ anArrayOrNil size ~= 2 or: [ anArrayOrNil includes: 0 ] ]) ifTrue: [ ^ self ].
	aGuestProcess rows: anArrayOrNil first columns: anArrayOrNil second
]

{ #category : 'instance creation' }
LPDockerContainer class >> newId [
	"64 hexadecimal digits"

	| random |
	random := Random new.
	^ String streamContents: [ :stream |
		  64 timesRepeat: [ stream nextPut: ('0123456789abcdef' at: (random nextInteger: 16)) ] ]
]

{ #category : 'instance creation' }
LPDockerContainer class >> on: aGuest [
	"For a guest that was not made by a request to the server."

	^ self new setGuest: aGuest
]

{ #category : 'accessing' }
LPDockerContainer >> arguments: anArray [
	"The command line, the program first."

	command := anArray
]

{ #category : 'accessing' }
LPDockerContainer >> autoRemove [

	^ autoRemove
]

{ #category : 'accessing' }
LPDockerContainer >> autoRemove: aBoolean [

	autoRemove := aBoolean
]

{ #category : 'accessing' }
LPDockerContainer >> cmd: anArray entrypoint: anotherOne [
	"As the request gave them, for inspect."

	arguments := anArray.
	entrypoint := anotherOne
]

{ #category : 'accessing' }
LPDockerContainer >> closesInput [
	"Whether the command's input ends with that of the client that is attached (StdinOnce)."

	^ closesInput
]

{ #category : 'accessing' }
LPDockerContainer >> commandLine [

	^ command
]

{ #category : 'private' }
LPDockerContainer >> commandText [
	"As docker ps gets it: the program and its arguments, those with a space in quotes."

	command ifEmpty: [ ^ '' ].
	^ ' ' join: (command asArray collectWithIndex: [ :each :index |
			   (index > 1 and: [ each includes: Character space ])
				   ifTrue: [ '''' , each , '''' ]
				   ifFalse: [ each ] ])
]

{ #category : 'accessing' }
LPDockerContainer >> environment [
	"The variables as given, and PATH when none of them is that."

	^ (environment anySatisfy: [ :each | each = 'PATH' or: [ each beginsWith: 'PATH=' ] ])
		  ifTrue: [ environment ]
		  ifFalse: [ environment copyWith: 'PATH=' , self class defaultPath ]
]

{ #category : 'accessing' }
LPDockerContainer >> environment: anArray [

	environment := anArray
]

{ #category : 'accessing' }
LPDockerContainer >> forwards [

	^ forwards
]

{ #category : 'accessing' }
LPDockerContainer >> guest [

	^ guest
]

{ #category : 'accessing' }
LPDockerContainer >> hostname [

	^ hostname
]

{ #category : 'accessing' }
LPDockerContainer >> hostname: aString [

	hostname := aString
]

{ #category : 'accessing' }
LPDockerContainer >> id [

	^ id
]

{ #category : 'accessing' }
LPDockerContainer >> image: aString [

	image := aString
]

{ #category : 'private' }
LPDockerContainer >> initialize [

	super initialize.
	id := self class newId.
	image := ''.
	environment := #(  ).
	hostname := id first: 12.
	autoRemove := false.
	tty := opensInput := closesInput := restarting := false.
	binds := mounts := devices := #(  ).
	directory := ''.
	portBindings := Dictionary new.
	forwards := OrderedCollection new.
	stopTimeout := 10
]

{ #category : 'responses' }
LPDockerContainer >> inspection [
	"What GET /containers/{id}/json answers."

	| state path |
	path := command ifEmpty: [ '' ] ifNotEmpty: [ command first ].
	state := Dictionary newFrom: {
			         ('Status' -> self state).
			         ('Running' -> guest isRunning).
			         ('Paused' -> false).
			         ('Restarting' -> false).
			         ('OOMKilled' -> false).
			         ('Dead' -> false).
			         ('Pid' -> (guest isRunning ifTrue: [ guest number ] ifFalse: [ 0 ])).
			         ('ExitCode' -> self exitCode).
			         ('Error' -> (startFailure ifNil: [ guest failure ifNil: [ '' ] ifNotNil: [ :error | error description ] ])).
			         ('StartedAt' -> (self timestamp: guest startedAt)).
			         ('FinishedAt' -> (self timestamp: guest finishedAt)) }.
	^ Dictionary newFrom: {
			  ('Id' -> id).
			  ('Created' -> (self timestamp: guest createdAt)).
			  ('Path' -> path).
			  ('Args' -> (command ifEmpty: [ #(  ) ] ifNotEmpty: [ command allButFirst asArray ])).
			  ('State' -> state).
			  ('Image' -> ('sha256:' , (id last: 64))).
			  ('Name' -> ('/' , guest name)).
			  ('RestartCount' -> 0).
			  ('Driver' -> 'linux-pharo').
			  ('Platform' -> 'linux').
			  ('Mounts' -> self mountList).
			  ('HostConfig' -> (Dictionary newFrom: {
						    ('Binds' -> binds).
						    ('Memory' -> (guest memoryLimit ifNil: [ 0 ])).
						    ('Devices' -> devices).
						    ('AutoRemove' -> autoRemove).
						    ('NetworkMode' -> 'bridge').
						    ('PortBindings' -> portBindings).
						    ('LogConfig' -> (Dictionary newFrom: {
								      ('Type' -> 'json-file').
								      ('Config' -> Dictionary new) })) })).
			  ('Config' -> (Dictionary newFrom: {
						    ('Hostname' -> hostname).
						    ('User' -> (guest process ifNil: [ '' ] ifNotNil: [ :process | process user ])).
						    ('Env' -> self environment).
						    ('Cmd' -> arguments).
						    ('Entrypoint' -> entrypoint).
						    ('Image' -> image).
						    ('Labels' -> Dictionary new).
						    ('Tty' -> tty).
						    ('OpenStdin' -> opensInput).
						    ('StdinOnce' -> closesInput).
						    ('AttachStdin' -> false).
						    ('AttachStdout' -> false).
						    ('AttachStderr' -> false).
						    ('WorkingDir' -> directory) })).
			  ('NetworkSettings' -> (Dictionary newFrom: {
						    ('Ports' -> self portMap).
						    ('Networks' -> (Dictionary newFrom: {
								      ('bridge' -> (Dictionary newFrom: {
											       ('IPAddress' -> self ipAddress) })) })) })) }
]

{ #category : 'private' }
LPDockerContainer >> ipAddress [

	^ (guest isRunning and: [ guest network notNil ]) ifTrue: [ guest address ] ifFalse: [ '' ]
]

{ #category : 'responses' }
LPDockerContainer >> listing [
	"What GET /containers/json says of me."

	| ports |
	ports := OrderedCollection new.
	forwards do: [ :each |
		ports add: (Dictionary newFrom: {
					 ('IP' -> each key).
					 ('PrivatePort' -> each value key).
					 ('PublicPort' -> each value value port).
					 ('Type' -> 'tcp') }) ].
	^ Dictionary newFrom: {
			  ('Id' -> id).
			  ('Names' -> { '/' , guest name }).
			  ('Image' -> image).
			  ('ImageID' -> ('sha256:' , (id last: 64))).
			  ('Command' -> self commandText).
			  ('Created' -> guest createdAt asUnixTime).
			  ('State' -> self state).
			  ('Status' -> (self statusAt: DateAndTime now)).
			  ('Ports' -> ports asArray).
			  ('Labels' -> Dictionary new).
			  ('Mounts' -> self mountList) }
]

{ #category : 'accessing' }
LPDockerContainer >> opensInput [

	^ opensInput
]

{ #category : 'accessing' }
LPDockerContainer >> portBindings [

	^ portBindings
]

{ #category : 'accessing' }
LPDockerContainer >> portBindings: aDictionary [
	"PortBindings of the request: '80/tcp' -> an array of HostIp and HostPort."

	portBindings := aDictionary
]

{ #category : 'private' }
LPDockerContainer >> portMap [
	"NetworkSettings.Ports: what leads where while the guest runs."

	| map |
	map := Dictionary new.
	forwards do: [ :each |
		(map at: each value key printString , '/tcp' ifAbsentPut: [ OrderedCollection new ]) add: (Dictionary newFrom: {
					 ('HostIp' -> each key).
					 ('HostPort' -> each value value port printString) }) ].
	^ map collect: [ :each | each asArray ]
]

{ #category : 'accessing' }
LPDockerContainer >> setGuest: aGuest [

	guest := aGuest.
	command := aGuest command ifNil: [ #(  ) ]
]

{ #category : 'private' }
LPDockerContainer >> sinceEnd: aDateAndTime [
	"A duration as the docker command says it."

	| seconds minutes hours |
	seconds := aDateAndTime asSeconds.
	seconds < 1 ifTrue: [ ^ 'Less than a second' ].
	seconds = 1 ifTrue: [ ^ '1 second' ].
	seconds < 60 ifTrue: [ ^ seconds printString , ' seconds' ].
	minutes := seconds // 60.
	minutes = 1 ifTrue: [ ^ 'About a minute' ].
	minutes < 60 ifTrue: [ ^ minutes printString , ' minutes' ].
	hours := (seconds / 3600) rounded.
	hours = 1 ifTrue: [ ^ 'About an hour' ].
	hours < 48 ifTrue: [ ^ hours printString , ' hours' ].
	hours < 336 ifTrue: [ ^ (hours // 24) printString , ' days' ].
	hours < 1440 ifTrue: [ ^ (hours // 24 // 7) printString , ' weeks' ].
	hours < 17520 ifTrue: [ ^ (hours // 24 // 30) printString , ' months' ].
	^ (hours // 24 // 365) printString , ' years'
]

{ #category : 'private' }
LPDockerContainer >> statusAt: aDateAndTime [

	startFailure ifNotNil: [ ^ 'Created' ].
	guest state == #running ifTrue: [ ^ 'Up ' , (self sinceEnd: aDateAndTime - guest startedAt) ].
	guest state == #exited ifTrue: [
		^ 'Exited (' , guest exitCode printString , ') ' , (self sinceEnd: aDateAndTime - guest finishedAt) , ' ago' ].
	^ 'Created'
]

{ #category : 'accessing' }
LPDockerContainer >> stopTimeout [

	^ stopTimeout
]

{ #category : 'accessing' }
LPDockerContainer >> stopTimeout: anInteger [

	stopTimeout := anInteger
]

{ #category : 'private' }
LPDockerContainer >> timestamp: aDateAndTime [
	"RFC 3339 in UTC, with nanoseconds, or Docker's time that never was."

	| utc |
	aDateAndTime ifNil: [ ^ '0001-01-01T00:00:00Z' ].
	utc := aDateAndTime asUTC.
	^ String streamContents: [ :stream |
		  utc year printOn: stream base: 10 length: 4 padded: true.
		  stream nextPut: $-.
		  utc monthIndex printOn: stream base: 10 length: 2 padded: true.
		  stream nextPut: $-.
		  utc dayOfMonth printOn: stream base: 10 length: 2 padded: true.
		  stream nextPut: $T.
		  utc hour printOn: stream base: 10 length: 2 padded: true.
		  stream nextPut: $:.
		  utc minute printOn: stream base: 10 length: 2 padded: true.
		  stream nextPut: $:.
		  utc second printOn: stream base: 10 length: 2 padded: true.
		  stream nextPut: $..
		  utc nanoSecond printOn: stream base: 10 length: 9 padded: true.
		  stream nextPut: $Z ]
]

{ #category : 'accessing' }
LPDockerContainer >> terminalAndInput: aDictionary [
	"Take from the body of a request to create how the command reads, writes and where it
	starts. The guest has the command already."

	tty := (aDictionary at: 'Tty' ifAbsent: [ false ]) == true.
	opensInput := (aDictionary at: 'OpenStdin' ifAbsent: [ false ]) == true.
	closesInput := (aDictionary at: 'StdinOnce' ifAbsent: [ false ]) == true.
	directory := (aDictionary at: 'WorkingDir' ifAbsent: [ nil ]) ifNil: [ '' ].
	guest process ifNotNil: [ :process |
		process
			terminal: tty;
			takesInput: opensInput.
		directory ifNotEmpty: [ process directory: directory ].
		self class
			size: ((aDictionary at: 'HostConfig' ifAbsent: [ nil ]) ifNotNil: [ :host | host at: 'ConsoleSize' ifAbsent: [ nil ] ])
			of: process ]
]

{ #category : 'accessing' }
LPDockerContainer >> tty [

	^ tty
]

{ #category : 'accessing' }
LPDockerContainer >> exitCode [
	"The one that ps and inspect show; what could not be started has one too."

	startFailure ifNil: [ ^ guest exitCode ifNil: [ 0 ] ].
	(startFailure includesSubstring: 'OCI runtime') ifFalse: [ ^ 0 ].
	^ ((startFailure includesSubstring: 'not found') or: [ startFailure includesSubstring: 'no such file' ])
		  ifTrue: [ 127 ]
		  ifFalse: [ 126 ]
]

{ #category : 'accessing' }
LPDockerContainer >> image [

	^ image
]

{ #category : 'accessing' }
LPDockerContainer >> restarting [
	"Whether the end that comes now is the first half of a restart."

	^ restarting
]

{ #category : 'accessing' }
LPDockerContainer >> restarting: aBoolean [

	restarting := aBoolean
]

{ #category : 'accessing' }
LPDockerContainer >> startFailure [
	"What Docker says because the command of the last start could not be started, or nil."

	^ startFailure
]

{ #category : 'accessing' }
LPDockerContainer >> startFailure: aStringOrNil [

	startFailure := aStringOrNil
]

{ #category : 'accessing' }
LPDockerContainer >> state [

	^ startFailure ifNil: [ guest state asString ] ifNotNil: [ 'created' ]
]

{ #category : 'accessing' }
LPDockerContainer >> devices: anArray [
	"HostConfig.Devices of the request"

	devices := anArray
]

{ #category : 'accessing' }
LPDockerContainer >> devices [

	^ devices
]

{ #category : 'accessing' }
LPDockerContainer >> binds: anArray mounts: anotherArray [
	"HostConfig.Binds of the request, and the LPDockerMounts that stand for them and for
	HostConfig.Mounts"

	binds := anArray.
	mounts := anotherArray
]

{ #category : 'accessing' }
LPDockerContainer >> mounts [

	^ mounts
]

{ #category : 'private' }
LPDockerContainer >> mountList [

	^ (mounts collect: [ :each | each inspection ]) asArray
]
