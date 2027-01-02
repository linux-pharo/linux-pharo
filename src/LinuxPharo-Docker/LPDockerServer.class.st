"
I answer part of the Docker Engine API for the guests of a hypervisor, so that the docker command talks to a Pharo image: run, create, start, stop, kill, wait, attach, exec, restart, cp, stats, events, logs, ps, inspect and rm. The page docs/design/hypervisor.md says what each does here and what is missing.

	server := LPDockerServer on: hypervisor.          ""which has an agent""
	server addImage: 'busybox' initrd: bytes command: #( 'sh' ).
	server start.
	""DOCKER_HOST=tcp://127.0.0.1:2375 docker run --rm busybox uname -a""

An image here is a name for an initrd and the command to run when the request names none. Of a request to create, Image, Entrypoint, Cmd, Env, User, Hostname, WorkingDir, Tty, OpenStdin, StdinOnce, StopTimeout, HostConfig.ConsoleSize, Binds, Mounts, Devices, Memory, AutoRemove and PortBindings are obeyed; of other limits I say in Warnings that they were ignored.

Published ports need a network: network: aSwitch gateway: aGateway, such as a VSSwitch and a VGGateway of mininet-pharo that is connected to it. Every container made afterwards is on the switch.

Files of this computer. docker run -v gives a container only what is in one of the directories of volumeRoots:, which are none at first: whoever can connect could otherwise read and write everything that the user of the image can. For the same reason --device /dev/kvm needs kvm:.

-v /var/run/docker.sock:/var/run/docker.sock gives a container a socket that I answer: docker in the guest starts machines next to it.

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
		'volumeRoots',
		'kvm',
		'startedAt',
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

{ #category : 'private' }
LPDockerServer >> addDevicesTo: aContainer [
	"Answer nil, or why one of the devices that the request asked for is not to be had."

	aContainer devices do: [ :each |
		| path |
		path := each at: 'PathOnHost' ifAbsent: [ '' ].
		path asFileReference exists ifFalse: [
			^ 'error gathering device information while adding custom device "' , path , '": no such file or directory' ].
		path = '/dev/kvm' ifFalse: [ ^ 'the only device that can be given to a container is /dev/kvm: ' , path ].
		kvm ifNil: [ ^ '/dev/kvm is not shared with this server (LINUX_PHARO_KVM=1)' ].
		aContainer guest kvm: kvm ].
	^ nil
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
	(segments = #( 'images' 'json' ) and: [ aMethod = #GET ]) ifTrue: [ ^ self listImages ].
	(segments = #( 'events' ) and: [ aMethod = #GET ]) ifTrue: [ ^ self events: aRequest ].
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
		segments last = 'archive' ifTrue: [
			container guest isRunning ifFalse: [
				^ self error: 400 message: 'the files of a container are there only while it runs: ' , reference ].
			^ self archive: container named: reference request: aRequest method: aMethod ].
		(segments size = 3 and: [ aMethod = #GET ]) ifTrue: [
			segments last = 'json' ifTrue: [ ^ self json: container inspection status: 200 ].
			segments last = 'stats' ifTrue: [ ^ self stats: container request: aRequest ].
			segments last = 'logs' ifTrue: [ ^ self logs: container request: aRequest ] ].
		(segments size = 3 and: [ aMethod = #POST ]) ifTrue: [
			segments last = 'start' ifTrue: [ ^ self start: container ].
			segments last = 'stop' ifTrue: [ ^ self stop: container request: aRequest ].
			segments last = 'restart' ifTrue: [ ^ self restart: container request: aRequest ].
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

	| body reference image name entrypoint cmd commandLine container guest hostConfig ports limit mounts sockets |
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
	limit := (hostConfig at: 'Memory' ifAbsent: [ nil ]) ifNil: [ 0 ].
	(limit > 0 and: [ limit < (6 * 1024 * 1024) ]) ifTrue: [ ^ self error: 400 message: 'Minimum memory limit allowed is 6MB' ].
	mounts := (((hostConfig at: 'Binds' ifAbsent: [ nil ]) ifNil: [ #(  ) ]) collect: [ :each | LPDockerMount fromBind: each ])
	          , (((hostConfig at: 'Mounts' ifAbsent: [ nil ]) ifNil: [ #(  ) ]) collect: [ :each | LPDockerMount fromMount: each ]).
	sockets := mounts select: [ :each | each isDockerSocket ].
	mounts := mounts reject: [ :each | each isDockerSocket ].
	mounts do: [ :each | (each problemWith: volumeRoots) ifNotNil: [ :reason | ^ self error: 400 message: reason ] ].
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
	container
		terminalAndInput: body;
		binds: ((hostConfig at: 'Binds' ifAbsent: [ nil ]) ifNil: [ #(  ) ]) mounts: mounts;
		devices: ((hostConfig at: 'Devices' ifAbsent: [ nil ]) ifNil: [ #(  ) ]).
	guest process ifNotNil: [ :process | process user: ((body at: 'User' ifAbsent: [ nil ]) ifNil: [ '' ]) ].
	mounts do: [ :each | guest addVolume: each volume ].
	sockets do: [ :each |
		guest addVolume: (LPGuestSocket path: each target do: [ :connection | self serve: connection ]) ].
	limit > 0 ifTrue: [ guest memoryLimit: limit ].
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

	| body exec |
	aContainer guest isRunning ifFalse: [ ^ self notRunning: aContainer ].
	aContainer guest process ifNil: [ ^ self error: 500 message: 'A container without a command cannot run another one' ].
	body := STONJSON fromString: aRequest contents.
	((body at: 'Cmd' ifAbsent: [ nil ]) ifNil: [ #(  ) ]) ifEmpty: [ ^ self error: 400 message: 'No exec command specified' ].
	exec := LPDockerExec on: aContainer request: body.
	"Whether there is this user is asked with a task that does nothing else."
	exec process user ifNotEmpty: [ :user |
		| process |
		process := (self task: $s with: #( '/' ) in: aContainer guest)
			           user: user;
			           yourself.
		process
			start;
			wait.
		process failure ifNotNil: [ :reason | ^ self error: 400 message: reason ] ].
	lock critical: [
		execs := execs reject: [ :each | each isOld ].
		execs at: exec id put: exec ].
	^ self json: (Dictionary newFrom: { ('Id' -> exec id) }) status: 201
]

{ #category : 'requests' }
LPDockerServer >> error: aStatus message: aString [

	^ self
		  json: (Dictionary newFrom: { ('message' -> aString) })
		  status: aStatus
]

{ #category : 'private' }
LPDockerServer >> filter: aKey values: values [
	"A block that says whether a container passes this filter of docker ps with a value, or what
	is wrong with the filter."

	| states other |
	aKey = 'name' ifTrue: [
		^ [ :container :value |
		  | regex |
		  regex := value asRegex.
		  (regex search: container guest name) or: [ regex search: '/' , container guest name ] ] ].
	aKey = 'id' ifTrue: [ ^ [ :container :value | container id beginsWith: value ] ].
	aKey = 'ancestor' ifTrue: [
		^ [ :container :value | (self plainImage: container image) = (self plainImage: value) ] ].
	aKey = 'exited' ifTrue: [ ^ [ :container :value | container state = 'exited' and: [ container exitCode = value asInteger ] ] ].
	"There are no labels."
	aKey = 'label' ifTrue: [ ^ [ :container :value | false ] ].
	aKey = 'status' ifTrue: [
		states := #( 'created' 'running' 'paused' 'restarting' 'removing' 'exited' 'dead' ).
		values do: [ :each |
			(states includes: each) ifFalse: [
				^ 'invalid filter ''status=' , each , ''': invalid value for state (' , each , '): must be one of ' , (', ' join: states) ] ].
		^ [ :container :value | container state = value ] ].
	(#( 'before' 'since' ) includes: aKey) ifTrue: [
		other := self containerFor: values first.
		other ifNil: [ ^ 'No such container: ' , values first ].
		^ aKey = 'before'
			  ifTrue: [ [ :container :value | container guest number < other guest number ] ]
			  ifFalse: [ [ :container :value | container guest number > other guest number ] ] ].
	aKey = 'volume' ifTrue: [
		^ [ :container :value | container mounts anySatisfy: [ :each | each target = value or: [ (each inspection at: 'Source') = value ] ] ] ].
	^ 'invalid filter ''' , aKey , ''''
]

{ #category : 'private' }
LPDockerServer >> plainImage: aString [

	^ (aString endsWith: ':latest') ifTrue: [ aString allButLast: 7 ] ifFalse: [ aString ]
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
		(container autoRemove and: [ container restarting not ]) ifTrue: [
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
	"An archive is read as it is needed, and everything else now."
	(aRequest method = #PUT or: [ aRequest entity isNil ]) ifFalse: [
		aRequest entity: (ZnEntity text: aRequest entity stream upToEnd asByteArray utf8Decoded) ].
	aRequest method = #PUT ifTrue: [
		"Whoever sends one listens only when all of it has gone."
		^ [ self answerSafely: aRequest path: segments ] ensure: [
			  aRequest entity ifNotNil: [ :entity | [ (entity stream next: 65536) isEmpty ] whileFalse ] ] ].
	^ self answerSafely: aRequest path: segments
]

{ #category : 'private' }
LPDockerServer >> answerSafely: aRequest path: segments [

	^ [ self answer: aRequest to: aRequest method path: segments ]
		  on: Error
		  do: [ :error | error return: (self error: 500 message: error description) ]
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
	volumeRoots := #(  ).
	startedAt := DateAndTime now.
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

	| guests filters limit |
	guests := hypervisor guests reverse.
	filters := (aRequest uri queryAt: 'filters' ifAbsent: [ nil ])
		           ifNil: [ Dictionary new ]
		           ifNotNil: [ :text | STONJSON fromString: text ].
	"As an array of values, or as a dictionary of them."
	filters := filters collect: [ :values | values isDictionary ifTrue: [ values keys ] ifFalse: [ values ] ].
	limit := (aRequest uri queryAt: 'limit' ifAbsent: [ '' ]) asInteger ifNil: [ 0 ].
	((self flag: 'all' of: aRequest) or: [ limit > 0 or: [ (filters includesKey: 'status') or: [ filters includesKey: 'exited' ] ] ]) ifFalse: [
		guests := guests select: [ :each | each isRunning ] ].
	filters keysAndValuesDo: [ :key :values |
		| test |
		test := self filter: key values: values.
		test isString ifTrue: [ ^ self error: 400 message: test ].
		guests := guests select: [ :each | values anySatisfy: [ :value | test value: (self containerOf: each) value: value ] ] ].
	limit > 0 ifTrue: [ guests := guests first: (limit min: guests size) ].
	^ self json: (guests collect: [ :each | (self containerOf: each) listing ]) status: 200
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
LPDockerServer >> refuseToStart: aContainer because: aString [
	"Before the guest was started. With --rm the docker command waits for the container to go."

	self unpublish: aContainer.
	aContainer startFailure: aString.
	aContainer autoRemove ifTrue: [ aContainer guest remove ].
	^ self error: 500 message: aString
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
		reader: [ :stream | ZnRequest readStreamingFrom: stream ];
		maximumNumberOfConcurrentConnections: 1024;
		bindingAddress: #[ 127 0 0 1 ];
		delegate: self;
		start.
	port = 0 ifTrue: [ port := server serverSocket localPort ]
]

{ #category : 'requests' }
LPDockerServer >> start: aContainer [

	"Answer when the command runs, or else why it does not."

	| guest problem |
	guest := aContainer guest.
	guest isRunning ifTrue: [ ^ ZnResponse statusCode: 304 ].
	problem := self publish: aContainer.
	problem ifNotNil: [ ^ self refuseToStart: aContainer because: 'driver failed programming external connectivity: ' , problem ].
	(self addDevicesTo: aContainer) ifNotNil: [ :reason | ^ self refuseToStart: aContainer because: reason ].
	aContainer startFailure: nil.
	guest start.
	guest waitStarted ifNotNil: [ :reason |
		(reason beginsWith: 'unable to find') ifFalse: [
			problem := 'failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: ' ].
		aContainer startFailure: (problem ifNil: [ '' ]) , reason.
		guest wait.
		^ self error: 400 message: aContainer startFailure ].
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
		process console forgetsAll.
		process
			start;
			waitStarted.
		process failure ifNotNil: [ ^ self error: 400 message: anExec failureText ].
		^ ZnResponse ok: (ZnEntity text: '') ].
	response := LPDockerStreamResponse on: process console from: 0 until: [ process hasEnded ].
	response
		raw: process terminal;
		kinds: anExec attached;
		detachKeys: anExec detachKeys;
		forgets;
		lastWords: [ process failure ifNil: [ '' ] ifNotNil: [ anExec failureText , String crlf ] ].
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
					   ('Arch' -> 'pharo') })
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
	(#( 'NanoCpus' 'CpuShares' 'CpuQuota' 'PidsLimit' ) anySatisfy: [ :each | asked value: host value: each ])
		ifTrue: [ warnings add: 'Of the limits only the one of the memory is supported: the others were ignored' ].
	(#( nil '' 'no' ) includes: (((host at: 'RestartPolicy' ifAbsent: [ nil ]) ifNil: [ Dictionary new ]) at: 'Name' ifAbsent: [ nil ]))
		ifFalse: [ warnings add: 'A restart policy is not supported and was ignored' ].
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

{ #category : 'requests' }
LPDockerServer >> archive: aContainer named: aReference request: aRequest method: aMethod [
	"docker cp: say what a file is, pack it with what is below it, or unpack an archive into a
	directory. The agent does it."

	| path notThere status process |
	path := aRequest uri queryAt: 'path' ifAbsent: [ '' ].
	path isEmpty ifTrue: [ ^ self error: 400 message: 'missing parameter in request query: path' ].
	(path beginsWith: '/') ifFalse: [ path := '/' , path ].
	notThere := [ self error: 404 message: 'Could not find the file ' , path , ' in container ' , aReference ].
	status := self fileStatus: path in: aContainer.
	status ifNil: [ ^ notThere value ].
	aMethod = #HEAD ifTrue: [
		| response |
		response := ZnResponse ok: (ZnEntity text: '').
		response headers at: 'X-Docker-Container-Path-Stat' put: status.
		^ response ].
	aMethod = #GET ifTrue: [
		process := self task: $t with: { path } in: aContainer guest.
		process start.
		^ (LPDockerStreamResponse on: process console from: 0 until: [ process hasEnded ])
			  raw: true;
			  kinds: #( #output );
			  forgets;
			  contentType: 'application/x-tar' header: 'X-Docker-Container-Path-Stat' value: status;
			  yourself ].
	aMethod = #PUT ifFalse: [ ^ self error: 404 message: 'Not implemented' ].
	process := self task: $x with: { path } in: aContainer guest.
	process
		takesInput: true;
		start.
	aRequest entity ifNotNil: [ :entity |
		| stream bytes |
		stream := entity stream.
		[ (bytes := stream next: 16384) isEmpty ] whileFalse: [
			process
				type: bytes;
				waitForRoom ] ].
	process closeInput.
	process wait = 0 ifTrue: [ ^ ZnResponse ok: (ZnEntity text: '') ].
	^ self error: 500 message: 'unpacking in ' , path , ' ended with error ' , process console contents trimBoth , ' of the guest''s kernel'
]

{ #category : 'requests' }
LPDockerServer >> events: aRequest [
	"What happens to the containers from now on, one line of JSON for each, until the client
	leaves. docker stats without a name asks for it too."

	| queue filters |
	queue := SharedQueue new.
	filters := (aRequest uri queryAt: 'filters' ifAbsent: [ nil ])
		           ifNil: [ Dictionary new ]
		           ifNotNil: [ :text | STONJSON fromString: text ].
	filters := filters collect: [ :values | values isDictionary ifTrue: [ values keys ] ifFalse: [ values ] ].
	hypervisor announcer
		when: LPGuestChanged
		do: [ :change |
			| container action |
			container := lock critical: [ containers at: change guest ifAbsent: [ nil ] ].
			action := Dictionary newFrom: { (#created -> 'create'). (#running -> 'start'). (#exited -> 'die'). (#removed -> 'destroy') }.
			container ifNotNil: [ queue nextPut: { container. (action at: change state). DateAndTime now } ] ]
		for: queue.
	^ LPDockerWaitResponse json: [ :stream |
		  [
		  [ self isGone: stream ] whileFalse: [
			  (Delay forMilliseconds: 100) wait.
			  [ queue isEmpty ] whileFalse: [
				  | event |
				  event := queue next.
				  (self event: event passes: filters) ifTrue: [
					  stream
						  nextPutAll: (self jsonOf: (self eventFrom: event)) asByteArray;
						  nextPut: 10;
						  flush ] ] ] ] ensure: [ hypervisor announcer unsubscribe: queue ].
		  nil ]
]

{ #category : 'private' }
LPDockerServer >> event: anArray passes: filters [

	| container |
	container := anArray first.
	(filters at: 'type' ifAbsent: [ #( 'container' ) ]) ifNotNil: [ :types | (types includes: 'container') ifFalse: [ ^ false ] ].
	(filters at: 'event' ifAbsent: [ nil ]) ifNotNil: [ :actions | (actions includes: anArray second) ifFalse: [ ^ false ] ].
	(filters at: 'container' ifAbsent: [ nil ]) ifNotNil: [ :names |
		(names anySatisfy: [ :each | container guest name = each or: [ container id beginsWith: each ] ]) ifFalse: [ ^ false ] ].
	^ true
]

{ #category : 'private' }
LPDockerServer >> eventFrom: anArray [

	| container attributes time |
	container := anArray first.
	time := anArray third.
	attributes := Dictionary newFrom: {
			              ('image' -> container image).
			              ('name' -> container guest name) }.
	anArray second = 'die' ifTrue: [ attributes at: 'exitCode' put: container exitCode printString ].
	^ Dictionary newFrom: {
			  ('status' -> anArray second).
			  ('id' -> container id).
			  ('from' -> container image).
			  ('Type' -> 'container').
			  ('Action' -> anArray second).
			  ('Actor' -> (Dictionary newFrom: {
						    ('ID' -> container id).
						    ('Attributes' -> attributes) })).
			  ('scope' -> 'local').
			  ('time' -> time asUnixTime).
			  ('timeNano' -> (time asUnixTime * 1000000000 + time nanoSecond)) }
]

{ #category : 'private' }
LPDockerServer >> fileStatus: aPath in: aContainer [
	"What the header X-Docker-Container-Path-Stat says of a file, or nil when there is none."

	| process fields mode goMode |
	process := self task: $s with: { aPath } in: aContainer guest.
	process start.
	process wait = 0 ifFalse: [ ^ nil ].
	fields := process console contents asByteArray utf8Decoded splitOn: Character space.
	mode := fields first asInteger.
	"The bits of Go for what it is, above the permissions."
	goMode := (mode bitAnd: 8r777)
	          + ((Dictionary newFrom: {
				            (8r40000 -> (1 bitShift: 31)).
				            (8r120000 -> (1 bitShift: 27)).
				            (8r60000 -> (1 bitShift: 26)).
				            (8r20000 -> ((1 bitShift: 26) + (1 bitShift: 21))).
				            (8r10000 -> (1 bitShift: 25)).
				            (8r140000 -> (1 bitShift: 24)) }) at: (mode bitAnd: 8r170000) ifAbsent: [ 0 ]).
	(mode bitAnd: 8r4000) > 0 ifTrue: [ goMode := goMode + (1 bitShift: 23) ].
	(mode bitAnd: 8r2000) > 0 ifTrue: [ goMode := goMode + (1 bitShift: 22) ].
	(mode bitAnd: 8r1000) > 0 ifTrue: [ goMode := goMode + (1 bitShift: 20) ].
	^ (self jsonOf: (Dictionary newFrom: {
				    ('name' -> ((aPath asPath basename) ifEmpty: [ '/' ])).
				    ('size' -> fields second asInteger).
				    ('mode' -> goMode).
				    ('mtime' -> (aContainer timestamp: (DateAndTime fromUnixTime: fields third asInteger))).
				    ('linkTarget' -> (' ' join: (fields allButFirst: 3))) })) utf8Encoded base64Encoded
]

{ #category : 'accessing' }
LPDockerServer >> kvm: aBlock [
	"Let docker run --device /dev/kvm have one: aBlock answers an LPKvm."

	kvm := aBlock
]

{ #category : 'requests' }
LPDockerServer >> restart: aContainer request: aRequest [
	"Stop it and start it again. Its files are then those of its image again."

	aContainer restarting: true.
	[
	self stop: aContainer request: aRequest.
	aContainer guest wait.
	"The ports are given back by whoever hears of the end, after it."
	100 timesRepeat: [ aContainer forwards isEmpty ifFalse: [ (Delay forMilliseconds: 20) wait ] ] ] ensure: [ aContainer restarting: false ].
	^ self start: aContainer
]

{ #category : 'requests' }
LPDockerServer >> stats: aContainer request: aRequest [
	"One sample or one each second. Each carries the one before, from which the docker command
	computes the share of the processor."

	| once before |
	once := (self flag: 'stream' of: aRequest) not.
	before := Dictionary new.
	^ LPDockerWaitResponse json: [ :stream |
		  | first |
		  first := true.
		  (once and: [ (self flag: 'one-shot' of: aRequest) not ]) ifTrue: [
			  before := self usageOf: aContainer after: before.
			  (Delay forSeconds: 1) wait ].
		  [
		  before := self usageOf: aContainer after: before.
		  stream
			  nextPutAll: (self jsonOf: before) asByteArray;
			  nextPut: 10;
			  flush.
		  once or: [
			  (Delay forSeconds: 1) wait.
			  self isGone: stream ] ] whileFalse.
		  nil ]
]

{ #category : 'private' }
LPDockerServer >> task: aCharacter with: anArray in: aGuest [

	^ (aGuest newProcess: anArray)
		  task: aCharacter;
		  yourself
]

{ #category : 'private' }
LPDockerServer >> usageOf: aContainer after: aDictionary [
	"A sample of /containers/{id}/stats. The time of the processor and the number of processes
	are what the kernel of the guest says; the memory is that of its programs and what its
	kernel has in use."

	| guest process sample fields text numbers limit used traffic now |
	guest := aContainer guest.
	now := DateAndTime now.
	sample := Dictionary newFrom: {
			          ('id' -> aContainer id).
			          ('name' -> ('/' , guest name)).
			          ('read' -> (aContainer timestamp: now)).
			          ('preread' -> (aDictionary at: 'read' ifAbsent: [ '0001-01-01T00:00:00Z' ])).
			          ('precpu_stats' -> (aDictionary at: 'cpu_stats' ifAbsent: [ Dictionary newFrom: { ('cpu_usage' -> (Dictionary newFrom: { ('total_usage' -> 0) })) } ])).
			          ('cpu_stats' -> (Dictionary newFrom: { ('cpu_usage' -> (Dictionary newFrom: { ('total_usage' -> 0) })) })).
			          ('memory_stats' -> Dictionary new).
			          ('pids_stats' -> Dictionary new).
			          ('blkio_stats' -> (Dictionary newFrom: { ('io_service_bytes_recursive' -> #(  )) })) }.
	(guest isRunning and: [ guest process notNil ]) ifFalse: [ ^ sample ].
	process := self task: $u with: #( '' ) in: guest.
	process start.
	process wait = 0 ifFalse: [ ^ sample ].
	text := process console contents.
	fields := [ :name |
		          (text lines detect: [ :each | each trimLeft beginsWith: name ] ifNone: [ name ]) trimLeft allButFirst: name size ].
	numbers := [ :name | ((fields value: name) substrings: ' ' , String tab) collect: [ :each | each asInteger ifNil: [ 0 ] ] ].
	limit := (numbers value: 'MemTotal:') first * 1024.
	used := limit - ((numbers value: 'MemAvailable:') first * 1024) + guest userMemorySize.
	limit := guest memoryLimit ifNil: [ limit ].
	sample at: 'cpu_stats' put: (Dictionary newFrom: {
				 ('cpu_usage' -> (Dictionary newFrom: {
							   "user, nice, system, idle, iowait, irq, softirq, in ticks of 10 ms"
							   ('total_usage' -> (((numbers value: 'cpu ') copyWithoutIndex: 4) inject: 0 into: [ :sum :each | sum + (each * 10000000) ])) })).
				 ('system_cpu_usage' -> (now asUnixTime * 1000000000 + now nanoSecond)).
				 ('online_cpus' -> 1) }).
	sample at: 'memory_stats' put: (Dictionary newFrom: {
				 ('usage' -> used).
				 ('limit' -> limit).
				 ('stats' -> Dictionary new) }).
	sample at: 'pids_stats' put: (Dictionary newFrom: { ('current' -> (numbers value: 'processes ') first) }).
	traffic := numbers value: 'eth0:'.
	traffic size >= 9 ifTrue: [
		sample at: 'networks' put: (Dictionary newFrom: {
					 ('eth0' -> (Dictionary newFrom: {
								   ('rx_bytes' -> traffic first).
								   ('tx_bytes' -> (traffic at: 9)) })) }) ].
	^ sample
]

{ #category : 'accessing' }
LPDockerServer >> volumeRoots: aCollectionOfPaths [
	"The directories of this computer that docker run -v may give to containers, with all that
	is in them."

	volumeRoots := aCollectionOfPaths asArray
]

{ #category : 'requests' }
LPDockerServer >> listImages [

	^ self
		  json: (images keys sorted collect: [ :name |
				   Dictionary newFrom: {
						   ('Id' -> ('sha256:' , (SHA256 hashMessage: name) hex)).
						   ('RepoTags' -> { ((name includes: $:) ifTrue: [ name ] ifFalse: [ name , ':latest' ]) }).
						   ('RepoDigests' -> #(  )).
						   ('ParentId' -> '').
						   ('Created' -> startedAt asUnixTime).
						   ('Size' -> (images at: name) key size).
						   ('SharedSize' -> -1).
						   ('Containers' -> -1).
						   ('Labels' -> Dictionary new) } ])
		  status: 200
]

{ #category : 'private' }
LPDockerServer >> serve: aGuestProcess [
	"A program in a guest has connected to the socket of Docker there: answer it as one that
	came over the network."

	[
	| stream |
	stream := LPGuestStream on: aGuestProcess.
	[
	[ server executeRequestResponseLoopOn: stream ]
		on: Error
		do: [ :error |
			error traceCr.
			error return: nil ] ] ensure: [ stream close ] ]
		forkAt: Processor userSchedulingPriority
		named: 'docker for a guest'
]
