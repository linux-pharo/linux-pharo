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
	hypervisor agent: 'the agent' asByteArray.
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
		nextPutAll: ('POST /containers/a/attach?stream=1&stdout=1&stderr=1 HTTP/1.1' , String crlf , 'Host: x' , String crlf , 'Connection: Upgrade'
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
	self create: 'r' body: '{"Image":"shell","Cmd":["step"],"OpenStdin":true}'.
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
	self create: 'f' body: '{"Image":"shell","Cmd":["step"],"OpenStdin":true}'.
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
	self assert: (warnings value: 'asking' value: '{"Image":"shell","HostConfig":{"NanoCpus":1,"RestartPolicy":{"Name":"always"}}}') size equals: 2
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

{ #category : 'helpers' }
LPDockerServerTest >> exchange: aPath body: aString with: aBlock [
	"Take over a connection as the docker command does; aBlock is evaluated after the head of
	the answer, and may take the stream. Answer that head and all that came after it."

	| socket stream head |
	socket := Socket newTCP.
	socket connectTo: #[ 127 0 0 1 ] port: server port.
	stream := SocketStream on: socket.
	stream binary.
	stream timeout: 20.
	^ [
	  stream
		  nextPutAll: ('POST ' , aPath , ' HTTP/1.1' , String crlf , 'Host: x' , String crlf , 'Connection: Upgrade' , String crlf
				   , 'Upgrade: tcp' , String crlf , 'Content-Type: application/json' , String crlf , 'Content-Length: '
				   , aString size printString , String crlf , String crlf , aString) asByteArray;
		  flush.
	  head := String streamContents: [ :all | [ all contents endsWith: String crlf , String crlf ] whileFalse: [ all nextPut: stream next asCharacter ] ].
	  aBlock cull: stream.
	  { head. stream upToEnd } ] ensure: [ stream close ]
]

{ #category : 'helpers' }
LPDockerServerTest >> execIn: aName body: aString [
	"The id"

	^ (STONJSON fromString: (self client: '/containers/' , aName , '/exec' method: #POST body: aString) contents) at: 'Id'
]

{ #category : 'helpers' }
LPDockerServerTest >> exitCodeOf: anId [

	^ (STONJSON fromString: (self get: '/exec/' , anId , '/json') contents) at: 'ExitCode'
]

{ #category : 'helpers' }
LPDockerServerTest >> running: aName [

	self create: aName body: '{"Image":"shell","Cmd":["sleep"]}'.
	self client: '/containers/' , aName , '/start' method: #POST body: nil
]

{ #category : 'tests' }
LPDockerServerTest >> testAttachWithInput [
	"docker run -i: the client sends, closes its side, and still reads."

	self
		assert: (self halfClose: 3 input: 'early' create: '{"Image":"shell","Cmd":["cat"],"OpenStdin":true,"StdinOnce":true}')
		equals: '3 b''\x01\x00\x00\x00\x00\x00\x00\x05early''' , String lf
]

{ #category : 'tests' }
LPDockerServerTest >> testDetachFromATerminal [
	"The docker command closes the connection when Ctrl-P Ctrl-Q is typed. That ends the
	answer, and not the command, which would read on."

	self
		assert: (self halfClose: 1 input: '' create: '{"Image":"shell","Cmd":["cat"],"Tty":true,"OpenStdin":true,"StdinOnce":true}')
		equals: '1 b''''' , String lf
]

{ #category : 'tests' }
LPDockerServerTest >> testDetachKeys [
	"Ctrl-P Ctrl-Q end the answer, and not the command. Ctrl-P and something else is typed."

	| answer |
	self create: 't' body: '{"Image":"shell","Cmd":["cat"],"Tty":true,"OpenStdin":true,"StdinOnce":true}'.
	self client: '/containers/t/start' method: #POST body: nil.
	#( '' #[ 16 17 ] '&detachKeys=ctrl-a%2Cb' #[ 1 98 ] ) pairsDo: [ :query :keys |
		answer := self exchange: '/containers/t/attach?stream=1&stdin=1&stdout=1&stderr=1' , query body: '' with: [ :stream |
			          stream
				          nextPutAll: #[ 97 16 98 ];
				          flush.
			          self assert: (stream next: 3) equals: #[ 97 16 98 ].
			          stream
				          nextPutAll: keys;
				          flush ].
		self assert: answer second isEmpty ].
	self assert: (((self inspect: 't') at: 'State') at: 'Running')
]

{ #category : 'tests' }
LPDockerServerTest >> testExec [

	| id answer info |
	self running: 'c'.
	id := self execIn: 'c' body: '{"Cmd":["fail","no"],"AttachStdout":true,"AttachStderr":true}'.
	answer := self exchange: '/exec/' , id , '/start' body: '{"Detach":false,"Tty":false}' with: [  ].
	self assert: (answer first beginsWith: 'HTTP/1.1 101 UPGRADED').
	self assert: answer second equals: #[ 2 0 0 0 0 0 0 3 ] , ('no' , String lf) asByteArray.
	info := STONJSON fromString: (self get: '/exec/' , id , '/json') contents.
	self assert: (info at: 'ExitCode') equals: 0.
	self deny: (info at: 'Running').
	self assert: ((info at: 'ProcessConfig') at: 'arguments') equals: #( 'no' ).
	self assert: (self client: '/exec/' , id , '/start' method: #POST body: '{}') code equals: 409.
	id := self execIn: 'c' body: '{"Cmd":["exit","6"]}'.
	self assert: (self client: '/exec/' , id , '/start' method: #POST body: '{"Detach":true}') code equals: 200.
	(Delay forMilliseconds: 300) wait.
	self assert: (self exitCodeOf: id) equals: 6.
	"None of it is in the logs of the container."
	self assert: (self logsOf: 'c' query: '') equals: ''
]

{ #category : 'tests' }
LPDockerServerTest >> testExecOfWhatIsNotThere [

	| id answer |
	self running: 'c'.
	id := self execIn: 'c' body: '{"Cmd":["missing"],"AttachStdout":true,"AttachStderr":true}'.
	answer := self exchange: '/exec/' , id , '/start' body: '{}' with: [  ].
	self assert: (answer second allButFirst: 8) asString
		equals: 'OCI runtime exec failed: exec failed: unable to start container process: exec: "missing": executable file not found in $PATH' , String crlf.
	self assert: (self exitCodeOf: id) equals: 127
]

{ #category : 'tests' }
LPDockerServerTest >> testExecOnATerminal [

	| id answer |
	self running: 'c'.
	id := self execIn: 'c' body: '{"Cmd":["size"],"Tty":true,"AttachStdin":true,"AttachStdout":true,"AttachStderr":true,"ConsoleSize":[24,80]}'.
	self assert: (self exitCodeOf: id) isNil.
	answer := self exchange: '/exec/' , id , '/start' body: '{"Tty":true}' with: [
		          self assert: (self client: '/exec/' , id , '/resize?h=40&w=132' method: #POST body: nil) code equals: 200 ].
	self assert: answer second asString equals: '40 132' , String lf
]

{ #category : 'tests' }
LPDockerServerTest >> testExecRefusals [

	self assert: (self client: '/exec/nothing/start' method: #POST body: '{}') code equals: 404.
	self running: 'c'.
	self assert: (self client: '/containers/c/exec' method: #POST body: '{"Cmd":[]}') code equals: 400.
	self client: '/containers/c/kill' method: #POST body: nil.
	self client: '/containers/c/wait' method: #POST body: nil.
	self assert: (self client: '/containers/c/exec' method: #POST body: '{"Cmd":["true"]}') code equals: 409
]

{ #category : 'tests' }
LPDockerServerTest >> testLogsKeepTheErrorsApart [

	self create: 'e' body: '{"Image":"shell","Cmd":["fail","no"]}'.
	self client: '/containers/e/start' method: #POST body: nil.
	self client: '/containers/e/wait' method: #POST body: nil.
	self assert: (self logsOf: 'e' query: '') asByteArray equals: #[ 2 0 0 0 0 0 0 3 ] , ('no' , String lf) asByteArray
]

{ #category : 'tests' }
LPDockerServerTest >> testTailOfSeveralPieces [

	| response tail |
	response := LPDockerStreamResponse on: LPGuestConsole new from: 0 until: [ true ].
	tail := [ :number :pieces |
		        response tail: number.
		        ((response lastLinesOf: pieces) collect: [ :each | each value ]) inject: '' into: [ :all :each | all , each ] ].
	{ { 1. 'three' , String lf }. { 2. 'two' , String lf , 'three' , String lf }. { 0. '' }.
	  { 3. 'one' , String lf , 'two' , String lf , 'three' , String lf }. { 9. 'one' , String lf , 'two' , String lf , 'three' , String lf } } do: [ :each |
		self
			assert: (tail value: each first value: {
						 (#output -> ('one' , String lf , 'tw')).
						 (#error -> ('o' , String lf)).
						 (#output -> ('three' , String lf)) })
			equals: each second ]
]

{ #category : 'tests' }
LPDockerServerTest >> testArchives [

	| response |
	self running: 'c'.
	response := self client: '/containers/c/archive?path=%2Fetc%2Fx' method: #HEAD body: nil.
	self assert: response code equals: 200.
	self
		assert: (STONJSON fromString: (response headers at: 'X-Docker-Container-Path-Stat') base64Decoded asString)
		equals: (STONJSON fromString: '{"name":"x","size":4096,"mode":2147484141,"mtime":"2001-09-09T01:46:40.000000000Z","linkTarget":""}').
	self assert: (self client: '/containers/c/archive?path=%2Fnowhere' method: #GET body: nil) code equals: 404.
	self assert: (self client: '/containers/c/archive?path=%2F' method: #PUT body: 'an archive') code equals: 200
]

{ #category : 'tests' }
LPDockerServerTest >> testCommandThatIsNotThere [

	| response |
	self create: 'm' body: '{"Image":"shell","Cmd":["missing"]}'.
	response := self client: '/containers/m/start' method: #POST body: nil.
	self assert: response code equals: 400.
	self assert: (response contents includesSubstring: 'executable file not found in $PATH').
	self assert: (((self inspect: 'm') at: 'State') at: 'Status') equals: 'created'.
	self assert: (((self inspect: 'm') at: 'State') at: 'ExitCode') equals: 127
]

{ #category : 'tests' }
LPDockerServerTest >> testFilters [

	| names |
	names := [ :query |
		         (STONJSON fromString: (self get: '/containers/json?' , query) contents) collect: [ :each | (each at: 'Names') first ] ].
	self running: 'web1'.
	self create: 'web2' body: '{"Image":"shell:latest","Cmd":["exit","3"]}'.
	self client: '/containers/web2/start' method: #POST body: nil.
	self client: '/containers/web2/wait' method: #POST body: nil.
	self create: 'db' body: '{"Image":"shell","Cmd":["sleep"]}'.
	self assert: (names value: '') equals: #( '/web1' ).
	self assert: (names value: 'all=1') equals: #( '/db' '/web2' '/web1' ).
	self assert: (names value: 'limit=2') equals: #( '/db' '/web2' ).
	self assert: (names value: 'all=1&filters=%7B%22name%22%3A%7B%22%5Eweb%22%3Atrue%7D%7D') equals: #( '/web2' '/web1' ).
	self assert: (names value: 'filters=%7B%22status%22%3A%5B%22created%22%5D%7D') equals: #( '/db' ).
	self assert: (names value: 'filters=%7B%22exited%22%3A%5B%223%22%5D%7D') equals: #( '/web2' ).
	self assert: (names value: 'all=1&filters=%7B%22before%22%3A%5B%22web2%22%5D%7D') equals: #( '/web1' ).
	self assert: (names value: 'all=1&filters=%7B%22ancestor%22%3A%5B%22shell%22%5D%7D') size equals: 3.
	self assert: (self get: '/containers/json?filters=%7B%22colour%22%3A%5B%22red%22%5D%7D') code equals: 400
]

{ #category : 'tests' }
LPDockerServerTest >> testMountsOnlyWhatIsShared [

	| ask |
	ask := [ :name :host | self create: name body: '{"Image":"shell","Cmd":["sleep"],"HostConfig":{' , host , '}}' ].
	self assert: ((ask value: 'a' value: '"Binds":["/usr:/d"]') contents includesSubstring: 'Mounts denied').
	server volumeRoots: #( '/usr' ).
	self assert: (ask value: 'b' value: '"Binds":["/usr/lib:/d:ro"]') code equals: 201.
	self assert: (ask value: 'c' value: '"Binds":["/usr/../etc:/d"]') code equals: 400.
	self assert: (ask value: 'd' value: '"Mounts":[{"Type":"bind","Source":"/usr/nothing","Target":"/d"}]') code equals: 400.
	self assert: (ask value: 'e' value: '"Memory":1000000') code equals: 400.
	self assert: (((self inspect: 'b') at: 'Mounts') first at: 'RW') equals: false.
	"/dev/null is there, and no device that is given away."
	ask value: 'f' value: '"Devices":[{"PathOnHost":"/dev/null","PathInContainer":"/dev/null"}]'.
	self assert: (self client: '/containers/f/start' method: #POST body: nil) code equals: 500
]

{ #category : 'tests' }
LPDockerServerTest >> testRestart [

	| started |
	self running: 'r'.
	started := (self inspect: 'r') at: 'State'.
	self assert: (self client: '/containers/r/restart?t=5' method: #POST body: nil) code equals: 204.
	self assert: (((self inspect: 'r') at: 'State') at: 'Running').
	self deny: (((self inspect: 'r') at: 'State') at: 'StartedAt') equals: (started at: 'StartedAt')
]

{ #category : 'tests' }
LPDockerServerTest >> testStats [

	| sample |
	self running: 's'.
	sample := STONJSON fromString: (self client: '/containers/s/stats?stream=0&one-shot=1' method: #GET body: nil) contents.
	self assert: ((sample at: 'memory_stats') at: 'usage') equals: 102400.
	self assert: ((sample at: 'pids_stats') at: 'current') equals: 2.
	self assert: (((sample at: 'cpu_stats') at: 'cpu_usage') at: 'total_usage') equals: 30000000
]

{ #category : 'tests' }
LPDockerServerTest >> testSocketInAContainer [
	"The stand-in asks GET /_ping at the socket, and its command writes the answer."

	| deadline |
	self create: 'd' body: '{"Image":"shell","Cmd":["sleep"],"HostConfig":{"Binds":["/var/run/docker.sock:/var/run/docker.sock"]}}'.
	self assert: (self client: '/containers/d/start' method: #POST body: nil) code equals: 204.
	deadline := DateAndTime now + 5 seconds.
	[ ((self logsOf: 'd' query: '') includesSubstring: 'OK') or: [ DateAndTime now > deadline ] ] whileFalse: [ (Delay forMilliseconds: 50) wait ].
	self assert: ((self logsOf: 'd' query: '') includesSubstring: 'HTTP/1.1 200 OK').
	self assert: ((STONJSON fromString: (self get: '/images/json') contents) first at: 'RepoTags') equals: #( 'shell:latest' )
]
