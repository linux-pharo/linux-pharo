"
The requests of the docker command, sent to an LPDockerServer over HTTP, with machines that stand in for a kernel.
"
Class {
	#name : 'LPDockerServerTest',
	#superclass : 'TestCase',
	#instVars : [
		'hypervisor',
		'server'
	],
	#category : 'LinuxPharo-Docker-Tests',
	#package : 'LinuxPharo-Docker-Tests'
}

{ #category : 'helpers' }
LPDockerServerTest >> get: aPath [

	^ self client: aPath method: #GET body: nil
]

{ #category : 'helpers' }
LPDockerServerTest >> client: aPath method: aMethod body: aString [

	| client |
	client := ZnClient new.
	client url: 'http://127.0.0.1:' , server port printString , aPath.
	aString ifNotNil: [ client entity: (ZnEntity with: aString type: ZnMimeType applicationJson) ].
	client method: aMethod.
	client execute.
	client close.
	^ client response
]

{ #category : 'running' }
LPDockerServerTest >> setUp [

	super setUp.
	hypervisor := LPHypervisor on: LPStandInKernel.
	server := LPDockerServer on: hypervisor.
	server
		addImage: 'shell' initrd: #[  ] command: nil;
		port: 0;
		start
]

{ #category : 'running' }
LPDockerServerTest >> tearDown [

	server stop.
	hypervisor guests do: [ :each |
		each kill.
		each remove ].
	super tearDown
]

{ #category : 'tests' }
LPDockerServerTest >> testCreateStartAndList [

	| id list |
	list := STONJSON fromString: (self get: '/v1.47/containers/json?all=1') contents.
	self assert: list isEmpty.
	id := (STONJSON fromString: (self client: '/v1.47/containers/create?name=web' method: #POST body: '{"Image":"shell:latest","Cmd":["sleep"]}') contents) at: 'Id'.
	self assert: id size equals: 64.
	self assert: (STONJSON fromString: (self get: '/v1.47/containers/json') contents) isEmpty.
	self assert: (self client: '/v1.47/containers/' , (id first: 12) , '/start' method: #POST body: nil) code equals: 204.
	self assert: (self client: '/v1.47/containers/web/start' method: #POST body: nil) code equals: 304.
	list := STONJSON fromString: (self get: '/v1.47/containers/json') contents.
	self assert: list size equals: 1.
	self assert: (list first at: 'Id') equals: id.
	self assert: (list first at: 'Names') equals: #( '/web' ).
	self assert: (list first at: 'Command') equals: 'sleep'.
	self assert: (list first at: 'State') equals: 'running'
]

{ #category : 'helpers' }
LPDockerServerTest >> bodyOf: aString [
	"What follows the head of a response."

	^ aString allButFirst: (aString findString: String crlf , String crlf) + 3
]

{ #category : 'helpers' }
LPDockerServerTest >> create: aName body: aString [

	^ self client: '/containers/create?name=' , aName method: #POST body: aString
]

{ #category : 'helpers' }
LPDockerServerTest >> frame: aString [
	"Output as the multiplexed stream carries it."

	^ (#[ 1 0 0 0 0 0 0 ] copyWith: aString size) , aString asByteArray
]

{ #category : 'helpers' }
LPDockerServerTest >> head: aString stream: aStream [
	"Send a request on a raw connection."

	aStream
		nextPutAll: (aString , String crlf , 'Host: 127.0.0.1' , String crlf , String crlf) asByteArray;
		flush
]

{ #category : 'helpers' }
LPDockerServerTest >> inspect: aName [

	^ STONJSON fromString: (self get: '/containers/' , aName , '/json') contents
]

{ #category : 'helpers' }
LPDockerServerTest >> logsOf: aName query: aString [

	| socket stream all |
	socket := Socket newTCP.
	socket connectTo: #[ 127 0 0 1 ] port: server port.
	stream := SocketStream on: socket.
	stream binary.
	[
	self head: 'GET /containers/' , aName , '/logs?stdout=1&stderr=1' , aString , ' HTTP/1.1' stream: stream.
	all := stream upToEnd ] ensure: [ stream close ].
	^ self bodyOf: all asString
]

{ #category : 'tests' }
LPDockerServerTest >> testAttachBeforeStart [

	| socket stream all text |
	self create: 'a' body: '{"Image":"shell","Cmd":["echo","hi"]}'.
	socket := Socket newTCP.
	socket connectTo: #[ 127 0 0 1 ] port: server port.
	stream := SocketStream on: socket.
	stream binary.
	stream timeout: 20.
	[
	stream
		nextPutAll: ('POST /containers/a/attach?stream=1&stdout=1 HTTP/1.1' , String crlf , 'Host: x' , String crlf , 'Connection: Upgrade'
				 , String crlf , 'Upgrade: tcp' , String crlf , 'Content-Length: 0' , String crlf , String crlf) asByteArray;
		flush.
	(Delay forMilliseconds: 200) wait.
	self client: '/containers/a/start' method: #POST body: nil.
	all := stream upToEnd ] ensure: [ stream close ].
	text := all asString.
	self assert: (text beginsWith: 'HTTP/1.1 101 UPGRADED').
	self assert: (self bodyOf: text) asByteArray equals: (self frame: 'hi' , String lf)
]

{ #category : 'tests' }
LPDockerServerTest >> testAttachToARunningContainer [

	| socket stream |
	self create: 'r' body: '{"Image":"shell","Cmd":["step"]}'.
	self client: '/containers/r/start' method: #POST body: nil.
	(Delay forMilliseconds: 300) wait.
	socket := Socket newTCP.
	socket connectTo: #[ 127 0 0 1 ] port: server port.
	stream := SocketStream on: socket.
	stream binary.
	[
	self head: 'POST /containers/r/attach?stream=1&stdout=1&stderr=1 HTTP/1.1' stream: stream.
	(Delay forMilliseconds: 300) wait.
	(hypervisor guestNamed: 'r') type: 'go' , String lf.
	"What was written before is for docker logs."
	self assert: (self bodyOf: stream upToEnd asString) asByteArray equals: (self frame: 'two' , String lf) ] ensure: [ stream close ]
]

{ #category : 'tests' }
LPDockerServerTest >> testAbandonedWaitsAndFollowsAreGivenUp [
	"docker run -d asks to wait and goes; a person ends docker logs -f."

	| deadline |
	self create: 'w' body: '{"Image":"shell","Cmd":["sleep"]}'.
	self client: '/containers/w/start' method: #POST body: nil.
	#( 'POST /containers/w/wait' 'GET /containers/w/logs?follow=1' ) do: [ :line |
		| socket stream |
		socket := Socket newTCP.
		socket connectTo: #[ 127 0 0 1 ] port: server port.
		stream := SocketStream on: socket.
		stream binary.
		self head: line , ' HTTP/1.1' stream: stream.
		(Delay forMilliseconds: 300) wait.
		stream close ].
	deadline := Time millisecondClockValue + 5000.
	[ server connectionCount > 0 and: [ Time millisecondClockValue < deadline ] ] whileTrue: [ (Delay forMilliseconds: 100) wait ].
	self assert: server connectionCount equals: 0
]

{ #category : 'helpers' }
LPDockerServerTest >> halfClose: aCount input: aString create: aBody [
	"What checks/hypervisor/half-close.py prints: a client that closes its side before the
	answer comes. It runs next to this process, which has to answer it."

	| script output deadline |
	script := (OSEnvironment current at: 'LINUX_PHARO_SRC' ifAbsent: [ '' ]) , '/../checks/hypervisor/half-close.py'.
	script asFileReference exists ifFalse: [ ^ self skip: 'LINUX_PHARO_SRC does not name the sources' ].
	output := FileReference newTempFilePrefix: 'half-close' suffix: '.txt'.
	[
	LibC system: ('(python3 "{1}" {2} {3} ''{4}'' ''{5}''; echo done) > "{6}" 2>&1 &' format: {
				 script.
				 server port.
				 aCount.
				 aString.
				 aBody.
				 output fullName }).
	deadline := DateAndTime now + 120 seconds.
	[ output exists and: [ output contents endsWith: 'done' , String lf ] ] whileFalse: [
		DateAndTime now > deadline ifTrue: [ self fail: 'half-close.py does not end' ].
		(Delay forMilliseconds: 50) wait ].
	^ output contents allButLast: 5 ] ensure: [ output ensureDelete ]
]

{ #category : 'tests' }
LPDockerServerTest >> testAttachLosesNothingOfAShortCommand [
	"The command writes and ends at once, and the client has closed its side before that. The
	VM hears of the closing only when it still watches the connection for more to read, which
	depends on how the request arrived; the watcher here makes that happen every time."

	| watcher |
	self timeLimit: 150 seconds.
	watcher := [ [
	           (server instVarNamed: 'server') connections copy do: [ :each | each socket ifNotNil: [ :socket | socket dataAvailable ] ].
	           (Delay forMilliseconds: 1) wait ] repeat ] forkAt: Processor activePriority + 1.
	[
	self
		assert: (self halfClose: 200 input: '' create: '{"Image":"shell","Cmd":["echo","hi"]}')
		equals: '200 b''\x01\x00\x00\x00\x00\x00\x00\x03hi\n''' , String lf ] ensure: [ watcher terminate ]
]

{ #category : 'tests' }
LPDockerServerTest >> testAutoRemove [

	| code done |
	self create: 'gone' body: '{"Image":"shell","Cmd":["exit","4"],"HostConfig":{"AutoRemove":true}}'.
	"The docker command asks for the removal before it starts the container."
	done := Semaphore new.
	[
	code := (STONJSON fromString: (self client: '/containers/gone/wait?condition=removed' method: #POST body: nil) contents) at: 'StatusCode'.
	done signal ] fork.
	(Delay forMilliseconds: 300) wait.
	self client: '/containers/gone/start' method: #POST body: nil.
	self deny: (done waitTimeoutSeconds: 8).
	self assert: code equals: 4.
	self assert: (STONJSON fromString: (self get: '/containers/json?all=1') contents) isEmpty
]

{ #category : 'tests' }
LPDockerServerTest >> testFollowLogs [

	| result done guest |
	self create: 'f' body: '{"Image":"shell","Cmd":["step"]}'.
	self client: '/containers/f/start' method: #POST body: nil.
	done := Semaphore new.
	[ result := self logsOf: 'f' query: '&follow=1'. done signal ] fork.
	guest := hypervisor guestNamed: 'f'.
	(Delay forMilliseconds: 500) wait.
	guest type: 'go' , String lf.
	self deny: (done waitTimeoutSeconds: 20).
	self assert: result asByteArray equals: (self frame: 'one' , String lf) , (self frame: 'two' , String lf)
]

{ #category : 'tests' }
LPDockerServerTest >> testIgnoredOptionsAreSaid [

	| warnings |
	warnings := [ :aName :aString | (STONJSON fromString: (self create: aName body: aString) contents) at: 'Warnings' ].
	self assert: (warnings value: 'plain' value: '{"Image":"shell","WorkingDir":"","OpenStdin":false,"HostConfig":{"Binds":null,"Memory":0}}') isEmpty.
	self assert: (warnings value: 'asking' value: '{"Image":"shell","WorkingDir":"/tmp","OpenStdin":true,"HostConfig":{"Binds":["/a:/b"],"Memory":1048576}}') size equals: 4
]

{ #category : 'tests' }
LPDockerServerTest >> testInspect [

	| info |
	self create: 'i' body: '{"Image":"shell","Cmd":["exit","7"],"Env":["A=1"],"Hostname":"h"}'.
	info := self inspect: 'i'.
	self assert: ((info at: 'State') at: 'Status') equals: 'created'.
	self assert: ((info at: 'State') at: 'StartedAt') equals: '0001-01-01T00:00:00Z'.
	self client: '/containers/i/start' method: #POST body: nil.
	self client: '/containers/i/wait' method: #POST body: nil.
	info := self inspect: 'i'.
	self assert: ((info at: 'State') at: 'Status') equals: 'exited'.
	self assert: ((info at: 'State') at: 'ExitCode') equals: 7.
	self assert: ((info at: 'State') at: 'Running') equals: false.
	self assert: (info at: 'Name') equals: '/i'.
	self assert: (info at: 'Path') equals: 'exit'.
	self assert: (info at: 'Args') equals: #( '7' ).
	self assert: ((info at: 'Config') at: 'Env') equals: { 'A=1'. 'PATH=' , LPDockerContainer defaultPath }.
	self assert: ((info at: 'HostConfig') at: 'AutoRemove') equals: false
]

{ #category : 'tests' }
LPDockerServerTest >> testLogs [

	self create: 'l' body: '{"Image":"shell","Cmd":["echo","hi"]}'.
	self assert: (self logsOf: 'l' query: '') equals: ''.
	self client: '/containers/l/start' method: #POST body: nil.
	self client: '/containers/l/wait' method: #POST body: nil.
	self assert: (self logsOf: 'l' query: '') asByteArray equals: (self frame: 'hi' , String lf).
	self assert: (self logsOf: 'l' query: '&tail=0') equals: ''.
	self assert: (self logsOf: 'l' query: '&tail=1') asByteArray equals: (self frame: 'hi' , String lf)
]

{ #category : 'tests' }
LPDockerServerTest >> testPublishedPorts [

	| switch gateway info |
	switch := LPStandInSwitch new.
	gateway := LPStandInGateway new.
	server network: switch gateway: gateway.
	self create: 'p' body: '{"Image":"shell","Cmd":["sleep"],"HostConfig":{"PortBindings":{"80/tcp":[{"HostIp":"","HostPort":"8080"}]}}}'.
	self client: '/containers/p/start' method: #POST body: nil.
	self assert: gateway open size equals: 1.
	info := self inspect: 'p'.
	self assert: ((((info at: 'NetworkSettings') at: 'Ports') at: '80/tcp') first at: 'HostPort') equals: '8080'.
	self assert: (((STONJSON fromString: (self get: '/containers/json') contents) first at: 'Ports') first at: 'PublicPort') equals: 8080.
	self client: '/containers/p/stop?t=5' method: #POST body: nil.
	self assert: gateway open isEmpty
]

{ #category : 'tests' }
LPDockerServerTest >> testStopKillAndRemove [

	self create: 's' body: '{"Image":"shell","Cmd":["sleep"]}'.
	self client: '/containers/s/start' method: #POST body: nil.
	self assert: (self client: '/containers/s' method: #DELETE body: nil) code equals: 409.
	self assert: (self client: '/containers/s/stop?t=5' method: #POST body: nil) code equals: 204.
	self assert: (self client: '/containers/s/stop' method: #POST body: nil) code equals: 304.
	self assert: (((self inspect: 's') at: 'State') at: 'ExitCode') equals: 143.
	self assert: (self client: '/containers/s/kill' method: #POST body: nil) code equals: 409.
	self client: '/containers/s/start' method: #POST body: nil.
	self assert: (self client: '/containers/s/kill?signal=HUP' method: #POST body: nil) code equals: 204.
	self client: '/containers/s/wait' method: #POST body: nil.
	self assert: (((self inspect: 's') at: 'State') at: 'ExitCode') equals: 129.
	self client: '/containers/s/start' method: #POST body: nil.
	self assert: (self client: '/containers/s?force=1' method: #DELETE body: nil) code equals: 204.
	self assert: (self client: '/containers/s' method: #DELETE body: nil) code equals: 404.
	self assert: (self client: '/containers/s/wait' method: #POST body: nil) code equals: 404
]

{ #category : 'tests' }
LPDockerServerTest >> testEndAndWait [

	self client: '/containers/create?name=once' method: #POST body: '{"Image":"shell","Cmd":["exit","3"]}'.
	self client: '/containers/once/start' method: #POST body: nil.
	self assert: (self get: '/containers/json') code equals: 200.
	self assert: ((STONJSON fromString: (self client: '/containers/once/wait' method: #POST body: nil) contents) at: 'StatusCode') equals: 3.
	self assert: (((STONJSON fromString: (self get: '/containers/json?all=1') contents) first at: 'Status') beginsWith: 'Exited (3)')
]

{ #category : 'tests' }
LPDockerServerTest >> testPing [

	| response |
	response := self get: '/_ping'.
	self assert: response code equals: 200.
	self assert: response contents equals: 'OK'.
	self assert: (response headers at: 'Api-Version') equals: '1.47'
]

{ #category : 'tests' }
LPDockerServerTest >> testRefusals [

	| client |
	self assert: (self client: '/containers/create' method: #POST body: '{"Image":"nothing"}') code equals: 404.
	self assert: (self client: '/containers/nobody/start' method: #POST body: nil) code equals: 404.
	self assert: (self client: '/containers/create?name=a' method: #POST body: '{"Image":"shell"}') code equals: 201.
	self assert: (self client: '/containers/create?name=a' method: #POST body: '{"Image":"shell"}') code equals: 409.
	client := ZnClient new.
	client url: 'http://127.0.0.1:' , server port printString , '/containers/json'.
	client request headers at: 'Origin' put: 'http://example.com'.
	client get; close.
	self assert: client response code equals: 403
]
