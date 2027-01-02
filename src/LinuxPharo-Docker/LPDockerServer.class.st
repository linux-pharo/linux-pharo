"
I answer part of the Docker Engine API for the guests of a hypervisor, so that the docker command talks to a Pharo image: run, create, start, stop, kill, wait, logs, ps, inspect and rm. The page docs/design/hypervisor.md says what each does here and what is missing.

	server := LPDockerServer on: hypervisor.
	server addImage: 'busybox' initrd: bytes command: #( 'sh' ).
	server start.
	""DOCKER_HOST=tcp://127.0.0.1:2375 docker run --rm busybox uname -a""

An image here is a name for an initrd and the command to run when the request names none. Of a request to create, Image, Entrypoint, Cmd, Env, Hostname, Tty, StopTimeout, HostConfig.AutoRemove and HostConfig.PortBindings are obeyed; of volumes, a working directory, standard input and resource limits I say in Warnings that they were ignored.

Published ports need a network: network: aSwitch gateway: aGateway, such as a VSSwitch and a VGGateway of mininet-pharo that is connected to it. Every container made afterwards is on the switch.

I listen on the loopback address only and ask for no password: whoever can connect controls the guests. A request that carries an Origin header comes from a web page and is refused.
"
Class {
	#name : 'LPDockerServer',
	#superclass : 'Object',
	#instVars : [
		'hypervisor',
		'images',
		'containers',
		'switch',
		'gateway',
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
	(segments = #( 'version' ) and: [ aMethod = #GET ]) ifTrue: [ ^ self version ].
	(segments = #( 'info' ) and: [ aMethod = #GET ]) ifTrue: [ ^ self info ].
	(segments = #( 'containers' 'json' ) and: [ aMethod = #GET ]) ifTrue: [ ^ self list: aRequest ].
	(segments = #( 'containers' 'create' ) and: [ aMethod = #POST ]) ifTrue: [ ^ self create: aRequest ].
	(segments size >= 2 and: [ segments first = 'containers' ]) ifTrue: [
		| reference container |
		reference := segments second.
		container := self containerFor: reference.
		container ifNil: [
			"As Docker says it for kill."
			^ self error: 404 message: (segments last = 'kill'
					   ifTrue: [ 'cannot kill container: ' , reference , ': ' ]
					   ifFalse: [ '' ]) , 'No such container: ' , reference ].
		(segments size = 2 and: [ aMethod = #DELETE ]) ifTrue: [ ^ self remove: container named: reference request: aRequest ].
		(segments size = 3 and: [ aMethod = #GET ]) ifTrue: [
			segments last = 'json' ifTrue: [ ^ self json: container inspection status: 200 ].
			segments last = 'logs' ifTrue: [ ^ self logs: container request: aRequest ] ].
		(segments size = 3 and: [ aMethod = #POST ]) ifTrue: [
			segments last = 'start' ifTrue: [ ^ self start: container ].
			segments last = 'stop' ifTrue: [ ^ self stop: container request: aRequest ].
			segments last = 'kill' ifTrue: [ ^ self kill: container named: reference request: aRequest ].
			segments last = 'wait' ifTrue: [ ^ self wait: container for: (aRequest uri queryAt: 'condition' ifAbsent: [ 'not-running' ]) ].
			segments last = 'attach' ifTrue: [ ^ self attach: container request: aRequest ] ] ].
	^ self error: 404 message: 'Not implemented'
]

{ #category : 'requests' }
LPDockerServer >> attach: aContainer request: aRequest [
	"The output from now on until the next end: what docker run in the foreground asks for
	before it starts the container."

	| guest from response |
	guest := aContainer guest.
	from := guest isRunning
		        ifTrue: [ guest console outputEnd ]
		        ifFalse: [ guest console position ].
	response := LPDockerStreamResponse on: guest from: from untilExits: guest exits + 1.
	response raw: aContainer tty.
	(aRequest headers at: 'Upgrade' ifAbsent: [ nil ]) ifNotNil: [ response upgrade ].
	^ response
]

{ #category : 'accessing' }
LPDockerServer >> connectionCount [
	"How many connections are open."

	^ server ifNil: [ 0 ] ifNotNil: [ server connections size ]
]

{ #category : 'private' }
LPDockerServer >> containerFor: aReference [
	"The container of this name, id or start of an id; nil when there is none."

	| guest |
	aReference isEmpty ifTrue: [ ^ nil ].
	guest := hypervisor guestNamed: aReference ifAbsent: [
		         hypervisor guests detect: [ :each | (self containerOf: each) id beginsWith: aReference ] ifNone: [ nil ] ].
	^ guest ifNotNil: [ self containerOf: guest ]
]

{ #category : 'private' }
LPDockerServer >> containerOf: aGuest [

	^ lock critical: [ containers at: aGuest ifAbsentPut: [ LPDockerContainer on: aGuest ] ]
]

{ #category : 'requests' }
LPDockerServer >> create: aRequest [

	| body reference image name entrypoint cmd commandLine container guest hostConfig ports |
	body := STONJSON fromString: aRequest contents.
	reference := body at: 'Image' ifAbsent: [ '' ].
	image := images at: reference ifAbsent: [
		         images
			         at: ((reference endsWith: ':latest') ifTrue: [ reference allButLast: 7 ] ifFalse: [ reference ])
			         ifAbsent: [ ^ self error: 404 message: 'No such image: ' , reference ] ].
	name := aRequest uri queryAt: 'name' ifAbsent: [ '' ].
	"A name is taken only by a name: the start of an id does not count."
	name isEmpty ifFalse: [
		(hypervisor guestNamed: name ifAbsent: [ nil ]) ifNotNil: [ :other |
			^ self error: 409 message: 'Conflict. The container name "/' , name , '" is already in use by container "' , (self containerOf: other) id
					, '". You have to remove (or rename) that container to be able to reuse that name.' ] ].
	entrypoint := body at: 'Entrypoint' ifAbsent: [ nil ].
	cmd := body at: 'Cmd' ifAbsent: [ nil ].
	commandLine := (entrypoint ifNil: [ #(  ) ])
	               , (cmd ifNil: [ entrypoint ifNil: [ image value ifNil: [ #(  ) ] ] ifNotNil: [ #(  ) ] ]).
	hostConfig := (body at: 'HostConfig' ifAbsent: [ nil ]) ifNil: [ Dictionary new ].
	ports := (hostConfig at: 'PortBindings' ifAbsent: [ nil ]) ifNil: [ Dictionary new ].
	(ports isNotEmpty and: [ gateway isNil ]) ifTrue: [
		^ self error: 500 message: 'Published ports need a network, and this server has none' ].
	container := LPDockerContainer new.
	guest := hypervisor create: (name ifEmpty: [ 'guest-' , (container id first: 12) ] ifNotEmpty: [ name ]).
	container setGuest: guest.
	container
		image: reference;
		arguments: commandLine;
		cmd: (cmd ifNil: [ image value ]) entrypoint: entrypoint;
		environment: ((body at: 'Env' ifAbsent: [ nil ]) ifNil: [ #(  ) ]);
		autoRemove: (hostConfig at: 'AutoRemove' ifAbsent: [ false ]) == true;
		tty: (body at: 'Tty' ifAbsent: [ false ]) == true;
		portBindings: ports.
	(body at: 'Hostname' ifAbsent: [ nil ]) ifNotNil: [ :text | text isEmpty ifFalse: [ container hostname: text ] ].
	(body at: 'StopTimeout' ifAbsent: [ nil ]) ifNotNil: [ :seconds | container stopTimeout: seconds ].
	guest initrd: image key.
	commandLine isEmpty ifFalse: [
		guest
			command: commandLine;
			environment: container environment;
			hostname: container hostname ].
	switch ifNotNil: [
		guest
			network: switch;
			gateway: gateway address;
			nameServer: '10.0.2.3' ].
	lock critical: [ containers at: guest put: container ].
	^ self
		  json: (Dictionary newFrom: {
					   ('Id' -> container id).
					   ('Warnings' -> (self warningsFor: body)) })
		  status: 201
]

{ #category : 'requests' }
LPDockerServer >> error: aStatus message: aString [

	^ self
		  json: (Dictionary newFrom: { ('message' -> aString) })
		  status: aStatus
]

{ #category : 'private' }
LPDockerServer >> flag: aName of: aRequest [

	^ #( '1' 'true' 'True' ) includes: (aRequest uri queryAt: aName ifAbsent: [ '' ])
]

{ #category : 'private' }
LPDockerServer >> guestChanged: aChange [
	"An ended container gives its ports back, and one made with --rm goes. This comes from a
	process above the guests: what takes long is forked."

	| guest container |
	guest := aChange guest.
	container := lock critical: [ containers at: guest ifAbsent: [ nil ] ].
	container ifNil: [ ^ self ].
	aChange state == #exited ifTrue: [
		self unpublish: container.
		container autoRemove ifTrue: [
			[ guest state == #exited ifTrue: [ guest remove ] ] forkAt: Processor activePriority ] ].
	aChange state == #removed ifTrue: [ lock critical: [ containers removeKey: guest ifAbsent: [  ] ] ]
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

{ #category : 'requests' }
LPDockerServer >> info [

	^ self
		  json: (Dictionary newFrom: {
					   ('Name' -> 'linux-pharo').
					   ('OSType' -> 'linux').
					   ('ServerVersion' -> 'linux-pharo').
					   ('Containers' -> hypervisor guests size).
					   ('Swarm' -> (Dictionary newFrom: { ('LocalNodeState' -> 'inactive') })) })
		  status: 200
]

{ #category : 'initialization' }
LPDockerServer >> initialize [

	super initialize.
	images := Dictionary new.
	containers := IdentityDictionary new.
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

{ #category : 'private' }
LPDockerServer >> isGone: aStream [
	"Whether the client of a request, which has nothing more to send, has closed its end."

	| socket |
	socket := aStream socket.
	socket dataAvailable ifTrue: [ socket receiveAvailableData ].
	^ socket isOtherEndClosed or: [ socket isConnected not ]
]

{ #category : 'requests' }
LPDockerServer >> kill: aContainer named: aReference request: aRequest [

	| guest signal number |
	guest := aContainer guest.
	guest isRunning ifFalse: [
		^ self error: 409 message: 'cannot kill container: ' , aReference , ': container ' , aContainer id , ' is not running' ].
	signal := (aRequest uri queryAt: 'signal' ifAbsent: [ '' ]) asUppercase.
	(signal beginsWith: 'SIG') ifTrue: [ signal := signal allButFirst: 3 ].
	number := (Dictionary newFrom: {
				   ('' -> 9).
				   ('KILL' -> 9).
				   ('HUP' -> 1).
				   ('INT' -> 2).
				   ('QUIT' -> 3).
				   ('USR1' -> 10).
				   ('USR2' -> 12).
				   ('TERM' -> 15) })
		          at: signal
		          ifAbsent: [ signal asInteger ifNil: [ ^ self error: 400 message: 'invalid signal: ' , signal ] ].
	guest signal: number.
	^ ZnResponse statusCode: 204
]

{ #category : 'requests' }
LPDockerServer >> list: aRequest [

	| guests filters names |
	guests := hypervisor guests.
	(self flag: 'all' of: aRequest) ifFalse: [ guests := guests select: [ :each | each isRunning ] ].
	"Of the filters of docker ps, name: a name that holds one of these."
	filters := aRequest uri queryAt: 'filters' ifAbsent: [ nil ].
	names := filters ifNotNil: [ (STONJSON fromString: filters) at: 'name' ifAbsent: [ nil ] ].
	names ifNotNil: [
		names isDictionary ifTrue: [ names := names keys ].
		guests := guests select: [ :each | names anySatisfy: [ :part | each name includesSubstring: part ] ] ].
	^ self json: (guests reverse collect: [ :each | (self containerOf: each) listing ]) status: 200
]

{ #category : 'requests' }
LPDockerServer >> logs: aContainer request: aRequest [

	| guest end tail response |
	guest := aContainer guest.
	end := ((self flag: 'follow' of: aRequest) and: [ guest isRunning ]) ifTrue: [ guest exits + 1 ] ifFalse: [ 0 ].
	response := LPDockerStreamResponse on: guest from: 0 untilExits: end.
	response endWhenClientLeaves: [ :stream | self isGone: stream ].
	response raw: aContainer tty.
	tail := aRequest uri queryAt: 'tail' ifAbsent: [ 'all' ].
	tail asInteger ifNotNil: [ :number | response tail: number ].
	^ response
]

{ #category : 'accessing' }
LPDockerServer >> network: aSwitch gateway: aGateway [
	"Put the containers made from now on, on aSwitch, behind aGateway, which is connected to it
	already; ports are published through it. The gateway answers address and
	forward:on:to:port:, whose answer is closed when the container ends."

	switch := aSwitch.
	gateway := aGateway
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
LPDockerServer >> publish: aContainer [
	"Lead the ports of this computer to the container. Answer nil, or why one could not."

	aContainer portBindings keysAndValuesDo: [ :spec :hosts |
		| containerPort |
		containerPort := (spec copyUpTo: $/) asInteger.
		(spec endsWith: '/udp') ifTrue: [ ^ 'Publishing UDP ports is not supported: ' , spec ].
		(hosts ifNil: [ #(  ) ]) do: [ :binding |
			| address number |
			address := (binding at: 'HostIp' ifAbsent: [ '' ]) ifNil: [ '' ].
			address isEmpty ifTrue: [ address := '127.0.0.1' ].
			number := ((binding at: 'HostPort' ifAbsent: [ '' ]) ifNil: [ '' ]) asInteger ifNil: [ 0 ].
			[
			aContainer forwards add: address -> (containerPort -> (gateway
						   forward: number
						   on: address
						   to: aContainer guest address
						   port: containerPort)) ]
				on: Error
				do: [ :error |
					self unpublish: aContainer.
					^ 'Bind for ' , address , ':' , number printString , ' failed: port is already allocated' ] ] ].
	^ nil
]

{ #category : 'requests' }
LPDockerServer >> remove: aContainer named: aReference request: aRequest [

	| guest |
	guest := aContainer guest.
	guest isRunning ifTrue: [
		(self flag: 'force' of: aRequest) ifFalse: [
			^ self error: 409 message: 'cannot remove container "' , aReference
					, '": container is running: stop the container before removing or force remove' ].
		guest kill ].
	guest state == #removed ifFalse: [ guest remove ].
	^ ZnResponse statusCode: 204
]

{ #category : 'private' }
LPDockerServer >> setHypervisor: aHypervisor [

	hypervisor := aHypervisor
]

{ #category : 'running' }
LPDockerServer >> start [

	hypervisor announcer when: LPGuestChanged do: [ :change | self guestChanged: change ] for: self.
	server := ZnServer on: port.
	"Every foreground run holds two, and every logs -f one."
	server
		maximumNumberOfConcurrentConnections: 1024;
		bindingAddress: #[ 127 0 0 1 ];
		delegate: self;
		start.
	port = 0 ifTrue: [ port := server serverSocket localPort ]
]

{ #category : 'requests' }
LPDockerServer >> start: aContainer [

	| guest problem |
	guest := aContainer guest.
	guest isRunning ifTrue: [ ^ ZnResponse statusCode: 304 ].
	problem := self publish: aContainer.
	problem ifNotNil: [ ^ self error: 500 message: 'driver failed programming external connectivity: ' , problem ].
	guest start.
	^ ZnResponse statusCode: 204
]

{ #category : 'running' }
LPDockerServer >> stop [

	server ifNotNil: [ server stop ].
	server := nil.
	hypervisor announcer unsubscribe: self
]

{ #category : 'requests' }
LPDockerServer >> stop: aContainer request: aRequest [
	"Ask, then cut the power after t seconds; without t, after the container's StopTimeout; with
	a negative t, wait without end."

	| guest seconds |
	guest := aContainer guest.
	guest isRunning ifFalse: [ ^ ZnResponse statusCode: 304 ].
	seconds := (aRequest uri queryAt: 't' ifAbsent: [ nil ]) ifNil: [ aContainer stopTimeout ] ifNotNil: [ :text | text asInteger ].
	seconds < 0 ifTrue: [ seconds := 365 * 24 * 60 * 60 ].
	guest stopTimeoutSeconds: seconds.
	^ ZnResponse statusCode: 204
]

{ #category : 'private' }
LPDockerServer >> unpublish: aContainer [

	aContainer forwards do: [ :each | each value value close ].
	aContainer forwards removeAll
]

{ #category : 'requests' }
LPDockerServer >> version [

	^ self
		  json: (Dictionary newFrom: {
					   ('Version' -> 'linux-pharo').
					   ('ApiVersion' -> '1.47').
					   ('MinAPIVersion' -> '1.24').
					   ('Os' -> 'linux').
					   ('Arch' -> 'wasm') })
		  status: 200
]

{ #category : 'private' }
LPDockerServer >> warningsFor: aBody [
	"What a request to create asks for and does not get."

	| host warnings asked |
	host := (aBody at: 'HostConfig' ifAbsent: [ nil ]) ifNil: [ Dictionary new ].
	"Whether a key has a value other than the one that the docker command sends for nothing."
	asked := [ :dictionary :key |
		         | value |
		         value := dictionary at: key ifAbsent: [ nil ].
		         value notNil and: [ value ~= false and: [ value ~= 0 and: [ value ~= '' and: [ value ~= #(  ) ] ] ] ] ].
	warnings := OrderedCollection new.
	((asked value: host value: 'Binds') or: [ asked value: host value: 'Mounts' ])
		ifTrue: [ warnings add: 'Volumes are not supported and were ignored' ].
	(asked value: aBody value: 'WorkingDir') ifTrue: [ warnings add: 'The working directory is not supported and was ignored' ].
	(asked value: aBody value: 'OpenStdin') ifTrue: [ warnings add: 'Standard input is not supported: the command reads nothing' ].
	((asked value: host value: 'Memory') or: [ asked value: host value: 'NanoCpus' ])
		ifTrue: [ warnings add: 'Resource limits are not supported and were ignored' ].
	^ warnings asArray
]

{ #category : 'requests' }
LPDockerServer >> wait: aContainer for: aCondition [
	"Answer at once with the status and headers, and with the body when the condition holds.
	What is waited for is settled now, before the client goes on to start the container."

	| guest next running |
	guest := aContainer guest.
	next := guest exits + 1.
	running := guest isRunning.
	^ LPDockerWaitResponse json: [ :stream |
		  | holds looked |
		  "Each of these takes up to 20 ms to say no."
		  holds := aCondition = 'removed'
			           ifTrue: [ [ guest state == #removed or: [
						             (Delay forMilliseconds: 20) wait.
						             false ] ] ]
			           ifFalse: [
				           (aCondition = 'next-exit' or: [ running ])
					           ifTrue: [ [ guest waitForExits: next milliseconds: 20 ] ]
					           ifFalse: [ [ true ] ] ].
		  looked := 0.
		  [ holds value or: [ (looked := looked + 1) \\ 25 = 0 and: [ self isGone: stream ] ] ] whileFalse.
		  holds value ifTrue: [
			  self jsonOf: (Dictionary newFrom: { ('StatusCode' -> (guest exitCode ifNil: [ 0 ])) }) ] ]
]
