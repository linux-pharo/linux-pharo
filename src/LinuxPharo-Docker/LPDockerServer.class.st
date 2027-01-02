"
I answer the first requests of the Docker Engine API for the guests of a hypervisor, so that the docker command talks to a Pharo image: ping, list, create, start, and wait, which docker run asks for on the way. The page docs/design/hypervisor.md says what is missing.

	server := LPDockerServer on: hypervisor.
	server addImage: 'busybox' initrd: bytes command: #( '/bin/sh' ).
	server start.
	""DOCKER_HOST=tcp://127.0.0.1:2375 docker ps""

An image here is a name for an initrd and the command to run when the request names none. Of a request to create, Image, Entrypoint and Cmd are obeyed; what else I ignore I say in Warnings.

I listen on the loopback address only and ask for no password: whoever can connect controls the guests. A request that carries an Origin header comes from a web page and is refused.
"
Class {
	#name : 'LPDockerServer',
	#superclass : 'Object',
	#instVars : [
		'hypervisor',
		'images',
		'ids',
		'commands',
		'port',
		'server',
		'lock'
	],
	#category : 'LinuxPharo-Docker',
	#package : 'LinuxPharo-Docker'
}

{ #category : 'instance creation' }
LPDockerServer class >> on: aHypervisor [

	^ self new setHypervisor: aHypervisor
]

{ #category : 'images' }
LPDockerServer >> addImage: aName initrd: aByteArray command: anArrayOrNil [

	images at: aName put: aByteArray -> anArrayOrNil
]

{ #category : 'requests' }
LPDockerServer >> answer: aRequest to: aMethod path: segments [

	(segments = #( '_ping' ) and: [ #( #GET #HEAD ) includes: aMethod ]) ifTrue: [ ^ self ping ].
	(segments = #( 'containers' 'json' ) and: [ aMethod = #GET ]) ifTrue: [ ^ self list: aRequest ].
	(segments = #( 'containers' 'create' ) and: [ aMethod = #POST ]) ifTrue: [ ^ self create: aRequest ].
	(segments size = 3 and: [ segments first = 'containers' and: [ aMethod = #POST ] ]) ifTrue: [
		segments last = 'start' ifTrue: [ ^ self start: segments second ].
		segments last = 'wait' ifTrue: [ ^ self wait: segments second for: (aRequest uri queryAt: 'condition' ifAbsent: [ 'not-running' ]) ] ].
	^ self error: 404 message: 'Not implemented'
]

{ #category : 'requests' }
LPDockerServer >> create: aRequest [

	| body reference image name command guest id warnings |
	body := STONJSON fromString: aRequest contents.
	reference := body at: 'Image' ifAbsent: [ '' ].
	image := images at: reference ifAbsent: [
		         images
			         at: ((reference endsWith: ':latest') ifTrue: [ reference allButLast: 7 ] ifFalse: [ reference ])
			         ifAbsent: [ ^ self error: 404 message: 'No such image: ' , reference ] ].
	name := aRequest uri queryAt: 'name' ifAbsent: [ '' ].
	(name isNotEmpty and: [ (self guestFor: name) notNil ]) ifTrue: [
		^ self error: 409 message: 'The container name "/' , name , '" is already in use' ].
	command := ((body at: 'Entrypoint' ifAbsent: [ nil ]) ifNil: [ #(  ) ])
	           , ((body at: 'Cmd' ifAbsent: [ nil ]) ifNil: [
			            (body at: 'Entrypoint' ifAbsent: [ nil ]) ifNil: [ image value ifNil: [ #(  ) ] ] ifNotNil: [ #(  ) ] ]).
	warnings := OrderedCollection new.
	(body at: 'Env' ifAbsent: [ nil ]) ifNotNil: [ :environment |
		environment isEmpty ifFalse: [ warnings add: 'Environment variables are not supported and were ignored' ] ].
	id := self newId.
	guest := hypervisor create: (name ifEmpty: [ 'guest-' , (id first: 12) ] ifNotEmpty: [ name ]).
	guest initrd: image key.
	command isEmpty ifFalse: [ guest command: command ].
	lock critical: [
		ids at: guest put: id.
		commands at: guest put: reference -> command ].
	^ self
		  json: (Dictionary newFrom: {
					   ('Id' -> id).
					   ('Warnings' -> warnings asArray) })
		  status: 201
]

{ #category : 'private' }
LPDockerServer >> describe: aGuest [

	| image now |
	image := lock critical: [ commands at: aGuest ifAbsent: [ '' -> (aGuest command ifNil: [ #(  ) ]) ] ].
	now := DateAndTime now.
	^ Dictionary newFrom: {
			  ('Id' -> (self idOf: aGuest)).
			  ('Names' -> { '/' , aGuest name }).
			  ('Image' -> image key).
			  ('ImageID' -> '').
			  ('Command' -> (' ' join: image value)).
			  ('Created' -> (aGuest createdAt asUnixTime)).
			  ('State' -> aGuest state asString).
			  ('Status' -> (self statusOf: aGuest at: now)).
			  ('Ports' -> #(  )).
			  ('Labels' -> Dictionary new).
			  ('Mounts' -> #(  )) }
]

{ #category : 'private' }
LPDockerServer >> duration: aDuration [
	"As docker ps says it, roughly: in the largest unit that fits."

	| seconds |
	seconds := aDuration asSeconds.
	seconds < 60 ifTrue: [ ^ seconds printString , ' seconds' ].
	seconds < 3600 ifTrue: [ ^ (seconds // 60) printString , ' minutes' ].
	^ (seconds // 3600) printString , ' hours'
]

{ #category : 'requests' }
LPDockerServer >> error: aStatus message: aString [

	^ self
		  json: (Dictionary newFrom: { ('message' -> aString) })
		  status: aStatus
]

{ #category : 'private' }
LPDockerServer >> guestFor: aReference [
	"The guest of this name, id or start of an id; nil when there is none."

	^ hypervisor guestNamed: aReference ifAbsent: [
		  aReference isEmpty ifTrue: [ ^ nil ].
		  hypervisor guests detect: [ :each | (self idOf: each) beginsWith: aReference ] ifNone: [ nil ] ]
]

{ #category : 'requests' }
LPDockerServer >> handleRequest: aRequest [
	"What ZnServer sends for each request. The path may begin with the version of the API
	that the client speaks."

	| segments |
	(aRequest headers at: 'Origin' ifAbsent: [ nil ]) ifNotNil: [ ^ self error: 403 message: 'Not for web pages' ].
	segments := aRequest uri segments ifNil: [ #(  ) ] ifNotNil: [ :all | all asArray ].
	(segments isNotEmpty and: [ segments first beginsWith: 'v1.' ]) ifTrue: [ segments := segments allButFirst ].
	^ [ self answer: aRequest to: aRequest method path: segments ]
		  on: LPHypervisorError , STONReaderError
		  do: [ :error | error return: (self error: 500 message: error messageText) ]
]

{ #category : 'private' }
LPDockerServer >> idOf: aGuest [
	"64 hexadecimal digits, made the first time they are asked for."

	^ lock critical: [ ids at: aGuest ifAbsentPut: [ self newId ] ]
]

{ #category : 'initialization' }
LPDockerServer >> initialize [

	super initialize.
	images := Dictionary new.
	ids := IdentityDictionary new.
	commands := IdentityDictionary new.
	port := 2375.
	lock := Mutex new
]

{ #category : 'private' }
LPDockerServer >> json: anObject status: aStatus [

	| response |
	response := ZnResponse statusCode: aStatus.
	response entity: (ZnEntity with: (self jsonOf: anObject) type: ZnMimeType applicationJson).
	^ response
]

{ #category : 'private' }
LPDockerServer >> jsonOf: anObject [
	"The same object may appear more than once, such as one empty array: JSON has no references."

	^ String streamContents: [ :stream |
		  (STON jsonWriter on: stream)
			  referencePolicy: #ignore;
			  nextPut: anObject ]
]

{ #category : 'requests' }
LPDockerServer >> list: aRequest [

	| all guests |
	all := #( '1' 'true' ) includes: (aRequest uri queryAt: 'all' ifAbsent: [ '' ]).
	guests := hypervisor guests.
	all ifFalse: [ guests := guests select: [ :each | each isRunning ] ].
	^ self json: (guests reverse collect: [ :each | self describe: each ]) status: 200
]

{ #category : 'private' }
LPDockerServer >> newId [

	| random |
	random := Random new.
	^ String streamContents: [ :stream |
		  64 timesRepeat: [ stream nextPut: ('0123456789abcdef' at: (random nextInteger: 16)) ] ]
]

{ #category : 'requests' }
LPDockerServer >> ping [

	| response |
	response := ZnResponse ok: (ZnEntity text: 'OK').
	response headers
		at: 'Api-Version' put: '1.47';
		at: 'Ostype' put: 'linux'.
	^ response
]

{ #category : 'accessing' }
LPDockerServer >> port [

	^ port
]

{ #category : 'accessing' }
LPDockerServer >> port: anInteger [
	"Before start. 0 for any free one."

	port := anInteger
]

{ #category : 'private' }
LPDockerServer >> setHypervisor: aHypervisor [

	hypervisor := aHypervisor
]

{ #category : 'running' }
LPDockerServer >> start [

	server := ZnServer on: port.
	server
		bindingAddress: #[ 127 0 0 1 ];
		delegate: self;
		start.
	port = 0 ifTrue: [ port := server serverSocket localPort ]
]

{ #category : 'requests' }
LPDockerServer >> start: aReference [

	| guest |
	guest := (self guestFor: aReference) ifNil: [ ^ self error: 404 message: 'No such container: ' , aReference ].
	guest isRunning ifTrue: [ ^ ZnResponse statusCode: 304 ].
	guest start.
	^ ZnResponse statusCode: 204
]

{ #category : 'requests' }
LPDockerServer >> wait: aReference for: aCondition [
	"Answer at once with the status and headers, and with the body when the guest has ended;
	at once with all when it is not running, unless the next end is asked for."

	| guest response |
	guest := (self guestFor: aReference) ifNil: [ ^ self error: 404 message: 'No such container: ' , aReference ].
	response := ZnResponse statusCode: 200.
	response entity: (LPDockerLateBody json: [
			 | code |
			 code := (aCondition = 'next-exit' or: [ guest isRunning ])
				         ifTrue: [ guest wait ]
				         ifFalse: [ guest exitCode ifNil: [ 0 ] ].
			 self jsonOf: (Dictionary newFrom: { ('StatusCode' -> code) }) ]).
	^ response
]

{ #category : 'private' }
LPDockerServer >> statusOf: aGuest at: aDateAndTime [

	aGuest state == #running ifTrue: [ ^ 'Up ' , (self duration: aDateAndTime - aGuest startedAt) ].
	aGuest state == #exited ifTrue: [
		^ 'Exited (' , aGuest exitCode printString , ') ' , (self duration: aDateAndTime - aGuest finishedAt) , ' ago' ].
	^ 'Created'
]

{ #category : 'running' }
LPDockerServer >> stop [

	server ifNotNil: [ server stop ].
	server := nil
]
