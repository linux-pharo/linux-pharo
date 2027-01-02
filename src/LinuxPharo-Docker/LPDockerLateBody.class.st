"
I am the body of a response that is not known yet when the response starts. The client of /containers/{id}/wait goes on only after the status and the headers have arrived, and reads the body when the container has ended. So I say my length at once, and write the JSON when I have it, filled up with spaces to that length.
"
Class {
	#name : 'LPDockerLateBody',
	#superclass : 'ZnEntity',
	#instVars : [
		'block'
	],
	#category : 'LinuxPharo-Docker',
	#package : 'LinuxPharo-Docker'
}

{ #category : 'accessing' }
LPDockerLateBody class >> designatedMimeType [
	"None: any type may be set, and matches: keeps me out of what is read."

	^ nil
]

{ #category : 'instance creation' }
LPDockerLateBody class >> json: aBlock [
	"aBlock answers the JSON, no longer than 64 bytes."

	^ self new
		  contentType: ZnMimeType applicationJson;
		  setBlock: aBlock;
		  yourself
]

{ #category : 'testing' }
LPDockerLateBody class >> matches: aMimeType [
	"I am not for reading what arrives: Zinc asks every kind of entity."

	^ false
]

{ #category : 'accessing' }
LPDockerLateBody >> contentLength [

	^ 64
]

{ #category : 'initialization' }
LPDockerLateBody >> setBlock: aBlock [

	block := aBlock
]

{ #category : 'writing' }
LPDockerLateBody >> writeOn: aStream [
	"The headers are in the stream already: send them before waiting."

	| json |
	aStream flush.
	json := block value.
	aStream nextPutAll: (json , (String new: self contentLength - json size withAll: Character space)) asByteArray
]
