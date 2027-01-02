"
I am the response of /containers/{id}/attach, /containers/{id}/logs and /exec/{id}/start: the output of a program, sent as it comes, and then the connection is closed. The output goes in the frames of Docker's multiplexed stream, which tell standard output and standard error apart. With a terminal (Tty) the bytes go as they are.

For attach and exec the client asks to take over the connection (Upgrade: tcp); I answer 101 and write the same. With input: what the client sends then goes to a process.
"
Class {
	#name : 'LPDockerStreamResponse',
	#superclass : 'ZnResponse',
	#instVars : [
		'console',
		'from',
		'over',
		'upgrade',
		'raw',
		'tail',
		'left',
		'kinds',
		'lastWords',
		'process',
		'closesInput',
		'contentType',
		'details',
		'forgets',
		'detachKeys',
		'detachKeysTyped'
	],
	#category : 'LinuxPharo-Docker',
	#package : 'LinuxPharo-Docker'
}

{ #category : 'instance creation' }
LPDockerStreamResponse class >> on: aGuestConsole from: aPosition until: aBlock [
	"The output after aPosition, until aBlock says that there will be no more."

	^ (self statusCode: 200) setConsole: aGuestConsole from: aPosition until: aBlock
]

{ #category : 'accessing' }
LPDockerStreamResponse >> contentType: aString header: aName value: anotherString [
	"For an answer that is not one of Docker's streams."

	contentType := aString.
	details := aName , ': ' , anotherString , String crlf
]

{ #category : 'accessing' }
LPDockerStreamResponse >> forgets [
	"Nobody else reads the console: what was sent is given up."

	forgets := true
]

{ #category : 'accessing' }
LPDockerStreamResponse >> detachKeys: aString [
	"What ends the answer when it is typed on a terminal, as the docker command names it: keys
	with commas between them, each a character or ctrl- and one. Empty for ctrl-p,ctrl-q."

	detachKeys := ((aString ifEmpty: [ 'ctrl-p,ctrl-q' ]) substrings: ',') collect: [ :key |
		              (key beginsWith: 'ctrl-')
			              ifTrue: [ key last asUppercase asInteger bitAnd: 31 ]
			              ifFalse: [ key first asInteger ] ]
]

{ #category : 'accessing' }
LPDockerStreamResponse >> endWhenClientLeaves: aBlock [
	"aBlock takes the stream and says whether the client has left. Not for a connection that
	was taken over: there a client that has nothing more to type closes its side and still
	reads."

	left := aBlock
]

{ #category : 'accessing' }
LPDockerStreamResponse >> input: aGuestProcess closes: aBoolean [
	"Give what the client sends to aGuestProcess, and with aBoolean the end of it too. On a
	terminal nothing ends its input: the client has detached then."

	process := aGuestProcess.
	closesInput := aBoolean
]

{ #category : 'accessing' }
LPDockerStreamResponse >> kinds: anArray [
	"#output, #error or both: what is sent."

	kinds := anArray
]

{ #category : 'accessing' }
LPDockerStreamResponse >> lastWords: aBlock [
	"What to send at the end, after everything else."

	lastWords := aBlock
]

{ #category : 'accessing' }
LPDockerStreamResponse >> raw: aBoolean [

	raw := aBoolean
]

{ #category : 'accessing' }
LPDockerStreamResponse >> setConsole: aGuestConsole from: aPosition until: aBlock [

	console := aGuestConsole.
	from := aPosition.
	over := aBlock.
	upgrade := raw := closesInput := forgets := false.
	details := ''.
	kinds := #( #output #error ).
	detachKeysTyped := 0.
	self detachKeys: ''.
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
LPDockerStreamResponse >> lastLinesOf: pieces [
	"The end of the output that begins tail lines before it."

	| lines |
	tail ifNil: [ ^ pieces ].
	lines := 0.
	pieces size to: 1 by: -1 do: [ :index |
		| text |
		text := (pieces at: index) value.
		text size to: 1 by: -1 do: [ :i |
			"The line feed at the very end ends the last line and begins none."
			((text at: i) = Character lf and: [ index < pieces size or: [ i < text size ] ]) ifTrue: [ lines := lines + 1 ].
			(lines = tail and: [ tail = 0 or: [ (text at: i) = Character lf and: [ index < pieces size or: [ i < text size ] ] ] ]) ifTrue: [
				^ { (pieces at: index) key -> (text allButFirst: i) } , (pieces allButFirst: index) ] ] ].
	^ pieces
]

{ #category : 'private' }
LPDockerStreamResponse >> passInputFrom: aStream [
	"In a process of its own: what the client sends goes to the program, until the client has
	closed its side or, on a terminal, the keys to detach have been typed."

	| bytes detached |
	detached := false.
	[ detached or: [ (bytes := self receiveFrom: aStream) isEmpty ] ] whileFalse: [
		raw ifTrue: [ detached := self passTyped: bytes ] ifFalse: [ process type: bytes ].
		process waitForRoom ].
	raw ifTrue: [
		left := [ :stream | true ].
		^ self ].
	closesInput ifTrue: [ process closeInput ]
]

{ #category : 'private' }
LPDockerStreamResponse >> passTyped: bytes [
	"Give bytes to the program, without the keys to detach; answer whether those were complete.
	The first of them wait here until it is clear whether the others follow."

	| typed |
	typed := ByteArray streamContents: [ :stream |
		         bytes do: [ :byte |
			         byte = (detachKeys at: detachKeysTyped + 1) ifFalse: [
				         stream nextPutAll: (detachKeys first: detachKeysTyped).
				         detachKeysTyped := 0 ].
			         byte = (detachKeys at: detachKeysTyped + 1)
				         ifTrue: [
					         detachKeysTyped := detachKeysTyped + 1.
					         detachKeysTyped = detachKeys size ifTrue: [
						         process type: stream contents.
						         ^ true ] ]
				         ifFalse: [ stream nextPut: byte ] ] ].
	process type: typed.
	^ false
]

{ #category : 'private' }
LPDockerStreamResponse >> receiveFrom: aStream [
	"The next bytes from the client, or none when it has closed its side."

	| socket bytes |
	socket := aStream socket.
	[
	bytes := ByteArray streamContents: [ :all |
		         [ all position < 4096 and: [ aStream isDataAvailable ] ] whileTrue: [ all nextPut: aStream next ] ].
	bytes isEmpty and: [ socket isConnected ] ] whileTrue: [ socket waitForDataFor: 10 ifClosed: [  ] ifTimedOut: [  ] ].
	^ bytes
]

{ #category : 'private' }
LPDockerStreamResponse >> send: aString of: aSymbol on: aStream [

	| bytes header |
	(aString isEmpty or: [ (kinds includes: aSymbol) not ]) ifTrue: [ ^ self ].
	bytes := aString asByteArray.
	raw ifFalse: [
		header := ByteArray new: 8.
		header at: 1 put: (aSymbol = #error ifTrue: [ 2 ] ifFalse: [ 1 ]).
		1 to: 4 do: [ :i | header at: 4 + i put: ((bytes size bitShift: 8 * (i - 4)) bitAnd: 255) ].
		bytes := header , bytes ].
	self write: bytes on: aStream
]

{ #category : 'private' }
LPDockerStreamResponse >> streamOutputOn: aStream [
	"Send what there is, and then what comes, until there is no more."

	| at first |
	at := from.
	first := true.
	[
	| ended seen pieces |
	"Looked at before reading, so that nothing written before the end is missed."
	ended := over value.
	seen := console position.
	pieces := console piecesFrom: at.
	at := pieces key.
	pieces := pieces value.
	first ifTrue: [ pieces := self lastLinesOf: pieces ].
	first := false.
	pieces do: [ :each | self send: each value of: each key on: aStream ].
	forgets ifTrue: [ console forgetUpTo: at ].
	ended ifTrue: [ ^ lastWords ifNotNil: [ self send: lastWords value of: #output on: aStream ] ].
	(left notNil and: [ left value: aStream ]) ifTrue: [ ^ self ].
	console isClosed
		ifTrue: [ (Delay forMilliseconds: 20) wait ]
		ifFalse: [ console waitPast: seen milliseconds: 100 ] ] repeat
]

{ #category : 'private' }
LPDockerStreamResponse >> write: bytes on: aStream [
	"Straight to the socket: once the client has closed its side, as docker run -i does at the
	end of its input, the stream writes no more and the socket is never ready to send, though
	the client still reads."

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

	| head crlf reader |
	crlf := String crlf.
	head := upgrade
		        ifTrue: [ 'HTTP/1.1 101 UPGRADED' , crlf , 'Connection: Upgrade' , crlf , 'Upgrade: tcp' , crlf ]
		        ifFalse: [ 'HTTP/1.1 200 OK' , crlf , 'Connection: close' , crlf ].
	contentType ifNil: [
		contentType := 'application/vnd.docker.' , (raw ifTrue: [ 'raw' ] ifFalse: [ 'multiplexed' ]) , '-stream' ].
	head := head , 'Content-Type: ' , contentType , crlf , details , 'Api-Version: 1.47' , crlf , crlf.
	aStream
		nextPutAll: head asByteArray;
		flush.
	process ifNotNil: [ reader := [ [ self passInputFrom: aStream ] on: Error do: [ :error | error return ] ] fork ].
	"An error that nobody handles would end the image, and all machines with it."
	[
	[ self streamOutputOn: aStream ]
		on: Error - NetworkError
		do: [ :error |
			error traceCr.
			error return: nil ] ] ensure: [ reader ifNotNil: [ reader terminate ] ]
]
