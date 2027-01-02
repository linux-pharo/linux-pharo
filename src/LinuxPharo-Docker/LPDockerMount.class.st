"
I am one directory or file of this computer that docker run -v or --mount gives to a container.

	LPDockerMount fromBind: '/srv/project:/src:ro'
"
Class {
	#name : 'LPDockerMount',
	#superclass : 'Object',
	#instVars : [
		'source',
		'target',
		'readOnly',
		'makesSource'
	],
	#category : 'LinuxPharo-Docker',
	#package : 'LinuxPharo-Docker'
}

{ #category : 'instance creation' }
LPDockerMount class >> fromBind: aString [
	"SOURCE:TARGET or SOURCE:TARGET:OPTIONS, where ro is the option that means something here. A
	source that is not there is made, as Docker does."

	| parts |
	parts := (aString splitOn: $:) asArray.
	^ self new
		  setSource: parts first
		  target: (parts at: 2 ifAbsent: [ parts first ])
		  readOnly: ((parts at: 3 ifAbsent: [ '' ]) splitOn: $,) asArray
		  makesSource: true
]

{ #category : 'instance creation' }
LPDockerMount class >> fromMount: aDictionary [
	"One of HostConfig.Mounts"

	^ self new
		  setSource: (aDictionary at: 'Source' ifAbsent: [ '' ])
		  target: (aDictionary at: 'Target' ifAbsent: [ '' ])
		  readOnly: ((aDictionary at: 'ReadOnly' ifAbsent: [ false ]) == true ifTrue: [ #( 'ro' ) ] ifFalse: [ #(  ) ])
		  makesSource: false
]

{ #category : 'responses' }
LPDockerMount >> inspection [

	^ Dictionary newFrom: {
			  ('Type' -> 'bind').
			  ('Source' -> source).
			  ('Destination' -> target).
			  ('Mode' -> (readOnly ifTrue: [ 'ro' ] ifFalse: [ '' ])).
			  ('RW' -> readOnly not).
			  ('Propagation' -> 'rprivate') }
]

{ #category : 'checking' }
LPDockerMount >> problemWith: roots [
	"Why this cannot be mounted, or nil. roots are the directories that may be; what is asked
	for has to be in one of them when all symbolic links in its path have been followed. A
	missing source is made when it was asked for with -v."

	| there missing real |
	(source beginsWith: '/') ifFalse: [ ^ 'named volumes are not supported: ' , source ].
	there := source asFileReference.
	missing := OrderedCollection new.
	[ there exists ] whileFalse: [
		missing addFirst: there basename.
		there := there parent ].
	(missing isNotEmpty and: [ makesSource not ]) ifTrue: [
		^ 'invalid mount config for type "bind": bind source path does not exist: ' , source ].
	real := self realPathOf: there fullName.
	(roots anySatisfy: [ :root | | allowed |
		 allowed := self realPathOf: root.
		 allowed = '/' or: [ real = allowed or: [ real beginsWith: allowed , '/' ] ] ]) ifFalse: [
		^ 'Mounts denied: ' , source , ' is not shared with this server (LINUX_PHARO_VOLUMES)' ].
	missing ifNotEmpty: [ source asFileReference ensureCreateDirectory ].
	^ nil
]

{ #category : 'private' }
LPDockerMount >> realPathOf: aString [

	^ LPFileServer realPathOf: aString
]

{ #category : 'initialization' }
LPDockerMount >> setSource: aString target: anotherString readOnly: options makesSource: aBoolean [

	source := aString.
	target := anotherString.
	readOnly := options includes: 'ro'.
	makesSource := aBoolean
]

{ #category : 'accessing' }
LPDockerMount >> target [

	^ target
]

{ #category : 'converting' }
LPDockerMount >> volume [
	"For the guest. Of a file the directory is served, and nothing of it but the file."

	| reference directory name |
	reference := source asFileReference.
	reference isDirectory
		ifTrue: [ directory := reference fullName ]
		ifFalse: [
			reference := (self realPathOf: source) asFileReference.
			directory := reference parent fullName.
			name := reference basename ].
	^ (LPGuestVolume
		   server: [
			   (LPFileServer on: directory)
				   only: name;
				   readOnly: readOnly;
				   yourself ]
		   target: target)
		  fileName: name;
		  readOnly: readOnly;
		  yourself
]

{ #category : 'testing' }
LPDockerMount >> isDockerSocket [
	"The socket of Docker's server, which here is not a file of this computer but me."

	^ #( '/var/run/docker.sock' '/run/docker.sock' ) includes: source
]
