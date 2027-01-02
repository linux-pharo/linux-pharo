"
I answer part of the Docker Engine API for the guests of a hypervisor, so that the docker command talks to a Pharo image: run, create, start, stop, kill, wait, attach, exec, logs, ps, inspect and rm. The page docs/design/hypervisor.md says what each does here and what is missing.

	server := LPDockerServer on: hypervisor.          ""which has an agent""
	server addImage: 'busybox' initrd: bytes command: #( 'sh' ).
	server start.
	""DOCKER_HOST=tcp://127.0.0.1:2375 docker run --rm busybox uname -a""

An image here is a name for an initrd and the command to run when the request names none. Of a request to create, Image, Entrypoint, Cmd, Env, Hostname, WorkingDir, Tty, OpenStdin, StdinOnce, StopTimeout, HostConfig.ConsoleSize, HostConfig.AutoRemove and HostConfig.PortBindings are obeyed; of volumes and resource limits I say in Warnings that they were ignored.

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
		'execs',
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
			segments last = 'attach' ifTrue: [ ^ self attach: container request: aRequest ].
			segments last = 'resize' ifTrue: [
				container guest isRunning ifFalse: [ ^ self notRunning: container ].
				^ self resize: container guest process request: aRequest ].
			segments last = 'exec' ifTrue: [ ^ self createExec: container request: aRequest ] ] ].
	(segments size = 3 and: [ segments first = 'exec' ]) ifTrue: [
		| exec |
		exec := lock critical: [ execs at: segments second ifAbsent: [ nil ] ].
		exec ifNil: [ ^ self error: 404 message: 'No such exec instance: ' , segments second ].
		(segments last = 'json' and: [ aMethod = #GET ]) ifTrue: [ ^ self json: exec inspection status: 200 ].
		(segments last = 'start' and: [ aMethod = #POST ]) ifTrue: [ ^ self startExec: exec request: aRequest ].
		(segments last = 'resize' and: [ aMethod = #POST ]) ifTrue: [ ^ self resize: exec process request: aRequest ] ].
	^ self error: 404 message: 'Not implemented'
]

{ #category : 'requests' }
LPDockerServer >> attach: aContainer request: aRequest [
	"The output from now on until the next end: what docker run in the foreground asks for
	before it starts the container."

	| guest end kinds response |
	guest := aContainer guest.
	end := guest exits + 1.
	response := LPDockerStreamResponse
		            on: guest console
		            from: (guest isRunning ifTrue: [ guest console outputEnd ] ifFalse: [ guest console position ])
		            until: [ guest exits >= end or: [ guest state == #removed ] ].
	response
		raw: aContainer tty;
		detachKeys: (aRequest uri queryAt: 'detachKeys' ifAbsent: [ '' ]).
	kinds := { ('stdout' -> #output). ('stderr' -> #error) } select: [ :each | self flag: each key of: aRequest ] thenCollect: [ :each | each value ].
	response kinds: kinds.
	((self flag: 'stdin' of: aRequest) and: [ aContainer opensInput and: [ guest process notNil ] ])
		ifTrue: [ response input: guest process closes: aContainer closesInput ].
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
		portBindings: ports.
	(body at: 'Hostname' ifAbsent: [ nil ]) ifNotNil: [ :text | text isEmpty ifFalse: [ container hostname: text ] ].
	(body at: 'StopTimeout' ifAbsent: [ nil ]) ifNotNil: [ :seconds | container stopTimeout: seconds ].
	guest initrd: image key.
	commandLine isEmpty ifFalse: [
		guest
			command: commandLine;
			environment: container environment;
			hostname: container hostname ].
	container terminalAndInput: body.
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
LPDockerServer >> createExec: aContainer request: aRequest [

	| body exec user |
	aContainer guest isRunning ifFalse: [ ^ self notRunning: aContainer ].
	aContainer guest process ifNil: [ ^ self error: 500 message: 'A container without a command cannot run another one' ].
	body := STONJSON fromString: aRequest contents.
	((body at: 'Cmd' ifAbsent: [ nil ]) ifNil: [ #(  ) ]) ifEmpty: [ ^ self error: 400 message: 'No exec command specified' ].
	user := (body at: 'User' ifAbsent: [ nil ]) ifNil: [ '' ].
	(#( '' 'root' '0' 'root:root' '0:0' ) includes: user) ifFalse: [ ^ self error: 400 message: 'Only root is supported, not the user ' , user ].
	exec := LPDockerExec on: aContainer request: body.
	lock critical: [ execs at: exec id put: exec ].
	^ self json: (Dictionary newFrom: { ('Id' -> exec id) }) status: 201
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
	aChange state == #removed ifTrue: [
		lock critical: [
			containers removeKey: guest ifAbsent: [  ].
			execs := execs reject: [ :each | each container == container ] ] ]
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
	execs := Dictionary new.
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
	response := LPDockerStreamResponse on: guest console from: 0 until: [ guest exits >= end or: [ guest state == #removed ] ].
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
LPDockerServer >> notRunning: aContainer [

	^ self error: 409 message: 'container ' , aContainer id , ' is not running'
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

{ #category : 'requests' }
LPDockerServer >> resize: aGuestProcess request: aRequest [

	| rows columns |
	rows := (aRequest uri queryAt: 'h' ifAbsent: [ '' ]) asInteger.
	columns := (aRequest uri queryAt: 'w' ifAbsent: [ '' ]) asInteger.
	(rows isNil or: [ columns isNil ]) ifTrue: [ ^ self error: 400 message: 'h and w have to be numbers' ].
	aGuestProcess ifNotNil: [ aGuestProcess rows: rows columns: columns ].
	^ ZnResponse ok: (ZnEntity text: '')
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

{ #category : 'requests' }
LPDockerServer >> startExec: anExec request: aRequest [

	| body process response |
	process := anExec process.
	process state == #created ifFalse: [ ^ self error: 409 message: 'Error: Exec command ' , anExec id , ' is already running' ].
	anExec container guest isRunning ifFalse: [ ^ self notRunning: anExec container ].
	body := aRequest contents isEmptyOrNil ifTrue: [ Dictionary new ] ifFalse: [ STONJSON fromString: aRequest contents ].
	LPDockerContainer size: (body at: 'ConsoleSize' ifAbsent: [ nil ]) of: process.
	(body at: 'Detach' ifAbsent: [ false ]) == true ifTrue: [
		process start.
		^ ZnResponse ok: (ZnEntity text: '') ].
	response := LPDockerStreamResponse on: process console from: 0 until: [ process hasEnded ].
	response
		raw: process terminal;
		kinds: anExec attached;
		detachKeys: anExec detachKeys;
		lastWords: [ anExec failureText ].
	process takesInput ifTrue: [ response input: process closes: true ].
	(aRequest headers at: 'Upgrade' ifAbsent: [ nil ]) ifNotNil: [ response upgrade ].
	process start.
	^ response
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
