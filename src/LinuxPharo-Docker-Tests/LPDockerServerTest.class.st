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
