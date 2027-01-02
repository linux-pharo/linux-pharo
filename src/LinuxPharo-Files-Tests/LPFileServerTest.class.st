"
An LPFileServer with a directory of this computer, asked as the kernel of a guest asks it. I stand in for the process that its answers are typed to.
"
Class {
	#name : 'LPFileServerTest',
	#superclass : 'TestCase',
	#instVars : [
		'directory',
		'server',
		'answers'
	],
	#category : 'LinuxPharo-Files-Tests',
	#package : 'LinuxPharo-Files-Tests'
}

{ #category : 'helpers' }
LPFileServerTest >> ask: aKind with: someBytes [
	"Send a request; answer the contents of the reply, or the number of the error."

	| answer |
	server nextPutAll: ((self number: someBytes size + 7 size: 4) , { aKind } , #[ 1 0 ] , someBytes) asByteArray asString from: #output.
	1000 timesRepeat: [ answers isEmpty ifTrue: [ (Delay forMilliseconds: 10) wait ] ].
	self deny: answers isEmpty.
	answer := answers next.
	self assert: (answer unsignedLongAt: 1 bigEndian: false) equals: answer size.
	^ (answer at: 5) = 7
		  ifTrue: [ answer unsignedLongAt: 8 bigEndian: false ]
		  ifFalse: [
			  self assert: (answer at: 5) equals: aKind + 1.
			  answer allButFirst: 7 ]
]

{ #category : 'helpers' }
LPFileServerTest >> number: anInteger size: aSize [

	^ ((0 to: aSize - 1) collect: [ :index | (anInteger bitShift: -8 * index) bitAnd: 255 ]) asByteArray
]

{ #category : 'helpers' }
LPFileServerTest >> read: aFid [

	| answer |
	(self ask: 12 with: (self number: aFid size: 4) , #[ 0 0 0 0 ]) isNumber ifTrue: [ ^ nil ].
	answer := self ask: 116 with: (self number: aFid size: 4) , (self number: 0 size: 8) , (self number: 1000 size: 4).
	^ (answer allButFirst: 4) asString
]

{ #category : 'helpers' }
LPFileServerTest >> serve: aBlock [
	"Make the server; fid 1 is its directory."

	server := LPFileServer on: directory fullName.
	aBlock value: server.
	server client: self.
	self assert: ((self ask: 100 with: (self number: 65536 size: 4) , (self string: '9P2000.L')) allButFirst: 6) asString equals: '9P2000.L'.
	self assert: (self ask: 104 with: (self number: 1 size: 4) , (self number: 16rFFFFFFFF size: 4) , (self string: '') , (self string: '') , (self number: 0 size: 4)) size equals: 13
]

{ #category : 'running' }
LPFileServerTest >> setUp [

	super setUp.
	answers := SharedQueue new.
	directory := FileLocator temp asFileReference / ('files-' , Random new next printString).
	(directory / 'inside') ensureCreateDirectory.
	(directory / 'inside' / 'file') writeStreamDo: [ :stream | stream nextPutAll: 'contents' ].
	(directory / 'other') writeStreamDo: [ :stream | stream nextPutAll: 'other' ]
]

{ #category : 'helpers' }
LPFileServerTest >> string: aString [

	^ (self number: aString size size: 2) , aString asByteArray
]

{ #category : 'running' }
LPFileServerTest >> tearDown [

	server ifNotNil: [ server close ].
	directory ensureDeleteAll.
	super tearDown
]

{ #category : 'helpers' }
LPFileServerTest >> type: someBytes [

	answers nextPut: someBytes
]

{ #category : 'helpers' }
LPFileServerTest >> walk: names to: aFid [
	"From the directory. Answer how many of the names are there, or the number of the error."

	| answer |
	answer := self ask: 110 with: (names
			           inject: (self number: 1 size: 4) , (self number: aFid size: 4) , (self number: names size size: 2)
			           into: [ :all :each | all , (self string: each) ]).
	^ answer isNumber ifTrue: [ answer ] ifFalse: [ answer unsignedShortAt: 1 bigEndian: false ]
]

{ #category : 'tests' }
LPFileServerTest >> testReadsAndWrites [

	self serve: [ :it |  ].
	self assert: (self walk: #( 'inside' 'file' ) to: 2) equals: 2.
	self assert: (self read: 2) equals: 'contents'.
	"lcreate turns a fid of the directory into the new file."
	self walk: #(  ) to: 3.
	self ask: 14 with: (self number: 3 size: 4) , (self string: 'new') , (self number: 1 size: 4) , (self number: 8r644 size: 4) , (self number: 0 size: 4).
	self assert: (self ask: 118 with: (self number: 3 size: 4) , (self number: 0 size: 8) , (self number: 5 size: 4) , 'hello' asByteArray) equals: #[ 5 0 0 0 ].
	self assert: (directory / 'new') contents equals: 'hello'.
	"mkdir, renameat, unlinkat"
	self ask: 72 with: (self number: 1 size: 4) , (self string: 'made') , (self number: 8r755 size: 4) , (self number: 0 size: 4).
	self assert: (directory / 'made') isDirectory.
	self ask: 74 with: (self number: 1 size: 4) , (self string: 'new') , (self number: 1 size: 4) , (self string: 'moved').
	self assert: (directory / 'moved') contents equals: 'hello'.
	self assert: (self ask: 76 with: (self number: 1 size: 4) , (self string: 'moved') , (self number: 0 size: 4)) isEmpty.
	self deny: (directory / 'moved') exists
]

{ #category : 'tests' }
LPFileServerTest >> testStaysInsideOfItsDirectory [

	self serve: [ :it |  ].
	self assert: (self walk: #( '..' ) to: 2) equals: 2.
	self assert: (self walk: #( 'inside/file' ) to: 2) equals: 2.
	self assert: (self walk: #( 'nothing' ) to: 2) equals: 2.
	"A link out of it can be made, and is a link for the guest to follow, not for me."
	self ask: 16 with: (self number: 1 size: 4) , (self string: 'out') , (self string: '/etc') , (self number: 0 size: 4).
	self assert: (self walk: #( 'out' ) to: 2) equals: 1.
	self assert: ((self ask: 22 with: (self number: 2 size: 4)) allButFirst: 2) asString equals: '/etc'.
	self assert: (self read: 2) isNil.
	self assert: (self walk: #( 'out' 'passwd' ) to: 3) equals: 1.
	self assert: (self ask: 120 with: (self number: 3 size: 4)) isEmpty.
	self assert: (self read: 3) isNil
]

{ #category : 'tests' }
LPFileServerTest >> testReadOnly [

	self serve: [ :it | it readOnly: true ].
	self walk: #( 'other' ) to: 2.
	self assert: (self ask: 12 with: (self number: 2 size: 4) , #[ 1 0 0 0 ]) equals: 30.
	self assert: (self read: 2) equals: 'other'.
	self assert: (self ask: 76 with: (self number: 1 size: 4) , (self string: 'other') , (self number: 0 size: 4)) equals: 30.
	self assert: (directory / 'other') exists
]

{ #category : 'tests' }
LPFileServerTest >> testOnlyOneFile [

	| answer |
	self serve: [ :it | it only: 'other' ].
	self assert: (self walk: #( 'inside' ) to: 2) equals: 2.
	self assert: (self walk: #( 'other' ) to: 2) equals: 1.
	self assert: (self read: 2) equals: 'other'.
	self walk: #(  ) to: 3.
	self ask: 12 with: (self number: 3 size: 4) , #[ 0 0 0 0 ].
	answer := self ask: 40 with: (self number: 3 size: 4) , (self number: 0 size: 8) , (self number: 4000 size: 4).
	self assert: answer size equals: 4 + 24 + 5
]

{ #category : 'tests' }
LPFileServerTest >> testRealPath [

	self assert: (LPFileServer realPathOf: '/proc/self/root/usr/../usr') equals: (LPFileServer realPathOf: '/usr').
	self assert: (LPFileServer realPathOf: '/there/is/nothing') isNil
]
