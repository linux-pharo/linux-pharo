"
I am the response of /containers/{id}/attach and /containers/{id}/logs: the output of a guest, sent as it comes, and then the connection is closed. The output goes in the frames of Docker's multiplexed stream, all of it as the standard output; a guest has one console. With a terminal (Tty) the bytes go as they are.

For attach the client asks to take over the connection (Upgrade: tcp); I answer 101 and write the same frames.
"
Class {
	#name : 'LPDockerStreamResponse',
	#superclass : 'ZnResponse',
	#instVars : [
		'guest',
		'from',
		'end',
		'upgrade',
		'raw',
		'tail',
		'left'
	],
	#category : 'LinuxPharo-Docker',
	#package : 'LinuxPharo-Docker'
}

{ #category : 'instance creation' }
LPDockerStreamResponse class >> on: aGuest from: aPosition untilExits: aNumber [
	"The output after aPosition, until the guest has ended aNumber times; 0 for only what is
	there."

	^ (self statusCode: 200) setGuest: aGuest from: aPosition until: aNumber
]

{ #category : 'accessing' }
LPDockerStreamResponse >> endWhenClientLeaves: aBlock [
	"aBlock takes the stream and says whether the client has left. Not for a connection that
	was taken over: there a client that has nothing to type closes its side and still reads."

	left := aBlock
]

{ #category : 'accessing' }
LPDockerStreamResponse >> raw: aBoolean [

	raw := aBoolean
]

{ #category : 'accessing' }
LPDockerStreamResponse >> setGuest: aGuest from: aPosition until: aNumber [

	guest := aGuest.
	from := aPosition.
	end := aNumber.
	upgrade := false.
	raw := false.
	self headers at: 'Connection' put: 'close'
]

{ #category : 'accessing' }
LPDockerStreamResponse >> tail: aNumber [
	"Of what is there at the start, only the last aNumber lines."

	tail := aNumber
]

{ #category : 'accessing' }
LPDockerStreamResponse >> upgrade [

	upgrade := true
]

{ #category : 'private' }
LPDockerStreamResponse >> lastLinesOf: aString [

	| starts index |
	tail ifNil: [ ^ aString ].
	tail = 0 ifTrue: [ ^ '' ].
	starts := OrderedCollection with: 1.
	1 to: aString size - 1 do: [ :i | (aString at: i) = Character lf ifTrue: [ starts add: i + 1 ] ].
	starts size <= tail ifTrue: [ ^ aString ].
	index := starts at: starts size - tail + 1.
	^ aString allButFirst: index - 1
]

{ #category : 'private' }
LPDockerStreamResponse >> send: aString on: aStream [

	| bytes header |
	aString isEmpty ifTrue: [ ^ self ].
	bytes := aString asByteArray.
	raw ifFalse: [
		header := ByteArray new: 8.
		header at: 1 put: 1.
		1 to: 4 do: [ :i | header at: 4 + i put: ((bytes size bitShift: 8 * (i - 4)) bitAnd: 255) ].
		bytes := header , bytes ].
	self write: bytes on: aStream
]

{ #category : 'private' }
LPDockerStreamResponse >> streamOutputOn: aStream [
	"Send what there is, and then what comes, until the guest has ended as often as asked."

	| console at first |
	console := guest console.
	at := from.
	first := true.
	[
	| over seen chunk |
	"Looked at before reading, so that nothing written before the end is missed."
	over := guest exits >= end or: [ guest state == #removed ].
	seen := console position.
	chunk := console outputFrom: at.
	self send: (first ifTrue: [ self lastLinesOf: chunk value ] ifFalse: [ chunk value ]) on: aStream.
	first := false.
	at := chunk key.
	over ifTrue: [ ^ self ].
	(left notNil and: [ left value: aStream ]) ifTrue: [ ^ self ].
	console isClosed
		ifTrue: [ (Delay forMilliseconds: 20) wait ]
		ifFalse: [ console waitPast: seen milliseconds: 100 ] ] repeat
]

{ #category : 'private' }
LPDockerStreamResponse >> write: bytes on: aStream [
	"Straight to the socket. The docker command closes its side as soon as it has nothing more
	to send, and still reads. When the VM has noticed that, which depends on how the request
	arrived, the stream writes no more and the socket is never ready to send."

	| socket sent idle |
	socket := aStream socket.
	sent := idle := 0.
	[ sent < bytes size ] whileTrue: [
		| count |
		count := socket primSocket: socket socketHandle sendData: bytes startIndex: sent + 1 count: bytes size - sent.
		sent := sent + count.
		idle := count > 0 ifTrue: [ 0 ] ifFalse: [ idle + 1 ].
		(socket socketError ~= 0 or: [ idle > 6000 ]) ifTrue: [ ConnectionClosed signal: 'The client does not read' ].
		count > 0 ifFalse: [ (Delay forMilliseconds: 10) wait ] ]
]

{ #category : 'writing' }
LPDockerStreamResponse >> writeOn: aStream [
	"The head, then the output: the server closes the connection after me."

	| head crlf |
	crlf := String crlf.
	head := upgrade
		        ifTrue: [ 'HTTP/1.1 101 UPGRADED' , crlf , 'Connection: Upgrade' , crlf , 'Upgrade: tcp' , crlf ]
		        ifFalse: [ 'HTTP/1.1 200 OK' , crlf , 'Connection: close' , crlf ].
	head := head , 'Content-Type: application/vnd.docker.' , (raw ifTrue: [ 'raw' ] ifFalse: [ 'multiplexed' ])
	        , '-stream' , crlf , 'Api-Version: 1.47' , crlf , crlf.
	aStream
		nextPutAll: head asByteArray;
		flush.
	self streamOutputOn: aStream
]
