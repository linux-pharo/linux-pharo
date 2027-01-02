"
I am the response of /containers/{id}/wait. The client goes on only after the status and the headers have arrived, and reads the body when what it waits for has happened. So I send my head at once, then ask my block for the status code, and close the connection after it.

The block is given the socket's stream, so that it can stop waiting for a client that has left: docker run -d asks and goes.
"
Class {
	#name : 'LPDockerWaitResponse',
	#superclass : 'ZnResponse',
	#instVars : [
		'block'
	],
	#category : 'LinuxPharo-Docker',
	#package : 'LinuxPharo-Docker'
}

{ #category : 'instance creation' }
LPDockerWaitResponse class >> json: aBlock [
	"aBlock takes the stream and answers the JSON, or nil when the client has left."

	^ (self statusCode: 200) setBlock: aBlock
]

{ #category : 'accessing' }
LPDockerWaitResponse >> setBlock: aBlock [

	block := aBlock.
	self headers at: 'Connection' put: 'close'
]

{ #category : 'writing' }
LPDockerWaitResponse >> writeOn: aStream [

	| crlf |
	crlf := String crlf.
	aStream
		nextPutAll: ('HTTP/1.1 200 OK' , crlf , 'Connection: close' , crlf , 'Content-Type: application/json' , crlf
				 , 'Api-Version: 1.47' , crlf , crlf) asByteArray;
		flush.
	"An error that nobody handles would end the image, and all machines with it. A client that
	has left is the server's to notice."
	([ block value: aStream ]
		 on: Error - NetworkError
		 do: [ :error |
			 error traceCr.
			 error return: nil ]) ifNotNil: [ :json |
		aStream
			nextPutAll: json asByteArray;
			flush ]
]
