"
I serve a directory of this computer to the kernel of a guest, which mounts it: a server of the protocol 9P2000.L (see net/9p and fs/9p of Linux). What the guest writes is written at once, and what changes here is seen there at the next look.

	LPFileServer on: '/srv/project'

My input arrives with nextPutAll:from:, as what the mounting task of the guest writes, and my answers are typed to my client, that task (LPGuestVolume).

- A fid, the guest's number for a file, stands for an open descriptor of the directory entry (O_PATH), and after an open for a second one to read and write.
- A walk takes one name at a time, never .. or a name with a slash, and never follows a symbolic link: links are for the guest to follow, among its own files. So nothing outside of my directory is reached, whatever the guest asks and whatever links it makes.
- buffer is what the host reads from and writes to, strings the names it was given last.
- readOnly: refuses what changes something. only: serves one name of the directory and no other.
- Everything is done as the user that runs the image. A change of owner that this user may not make is passed over in silence, as the programs of a container expect to be root.

The requests are answered one after the other in a process of mine; the system calls are made in a thread of the host (LPHostThread), so the image goes on.
"
Class {
	#name : 'LPFileServer',
	#superclass : 'Object',
	#instVars : [
		'path',
		'readOnly',
		'only',
		'client',
		'queue',
		'process',
		'thread',
		'fids',
		'buffer',
		'strings',
		'message',
		'position',
		'limit',
		'mounted',
		'failure',
		'isArm'
	],
	#category : 'LinuxPharo-Files',
	#package : 'LinuxPharo-Files'
}

{ #category : 'instance creation' }
LPFileServer class >> on: aPath [

	^ self new setPath: aPath
]

{ #category : 'instance creation' }
LPFileServer class >> realPathOf: aPath [
	"Where a path of the host leads when all symbolic links are followed; nil when it leads to
	nothing."

	| thread name bytes descriptor count |
	thread := LPHostThread started.
	^ [
	  name := ByteArray newPinned: aPath utf8Encoded size + 1.
	  name replaceFrom: 1 to: name size - 1 with: aPath utf8Encoded startingAt: 1.
	  "openat with O_PATH | O_CLOEXEC"
	  descriptor := thread call: #( 257 56 ) with: {
			                -100.
			                (LPHostThread addressOf: name).
			                8r12000000.
			                0 }.
	  descriptor < 0
		  ifTrue: [ nil ]
		  ifFalse: [
			  name := ByteArray newPinned: 64.
			  name replaceFrom: 1 to: 14 + descriptor printString size with: ('/proc/self/fd/' , descriptor printString) asByteArray startingAt: 1.
			  bytes := ByteArray newPinned: 4096.
			  count := thread call: #( 267 78 ) with: {
					           -100.
					           (LPHostThread addressOf: name).
					           (LPHostThread addressOf: bytes).
					           bytes size }.
			  thread close: descriptor.
			  count < 0 ifTrue: [ nil ] ifFalse: [ (bytes first: count) utf8Decoded ] ] ] ensure: [ thread release ]
]

{ #category : 'accessing' }
LPFileServer class >> requests [
	"The selectors for the numbers of the requests."

	^ Dictionary newFrom: {
			  (8 -> #statfs).
			  (12 -> #open).
			  (14 -> #create).
			  (16 -> #symlink).
			  (18 -> #makeNode).
			  (20 -> #rename).
			  (22 -> #readLink).
			  (24 -> #attributes).
			  (26 -> #setAttributes).
			  (30 -> #extendedAttributes).
			  (40 -> #readDirectory).
			  (50 -> #sync).
			  (52 -> #lock).
			  (54 -> #getLock).
			  (70 -> #link).
			  (72 -> #makeDirectory).
			  (74 -> #renameAt).
			  (76 -> #unlinkAt).
			  (100 -> #version).
			  (104 -> #attach).
			  (108 -> #flushRequest).
			  (110 -> #walk).
			  (116 -> #read).
			  (118 -> #write).
			  (120 -> #clunk).
			  (122 -> #remove) }
]

{ #category : 'private' }
LPFileServer >> addressOf: aString [
	"Of the string with a zero behind it. I hold on to the last five."

	| bytes pinned |
	bytes := aString isString ifTrue: [ aString utf8Encoded ] ifFalse: [ aString ].
	pinned := ByteArray newPinned: bytes size + 1.
	pinned replaceFrom: 1 to: bytes size with: bytes startingAt: 1.
	strings addFirst: pinned.
	strings size > 5 ifTrue: [ strings removeLast ].
	^ LPHostThread addressOf: pinned
]

{ #category : 'requests' }
LPFileServer >> attach [

	| fid descriptor |
	fid := self long.
	descriptor := self call: #( 257 56 ) with: {
			              -100.
			              (self addressOf: path).
			              (8r12000000 bitOr: self directoryFlag).
			              0 }.
	descriptor < 0 ifTrue: [ ^ self refuse: descriptor ].
	self fid: fid put: descriptor.
	^ self qidOf: descriptor
]

{ #category : 'requests' }
LPFileServer >> attributes [

	| fid status |
	fid := self long.
	status := self statusOf: (self descriptorOf: fid).
	^ ByteArray streamContents: [ :stream |
		  self put: 16r7FF size: 8 on: stream.
		  stream nextPutAll: (self qidFrom: status).
		  self put: (status unsignedShortAt: 29 bigEndian: false) size: 4 on: stream.
		  self put: (status unsignedLongAt: 21 bigEndian: false) size: 4 on: stream.
		  self put: (status unsignedLongAt: 25 bigEndian: false) size: 4 on: stream.
		  self put: (status unsignedLongAt: 17 bigEndian: false) size: 8 on: stream.
		  "The number of a device: nobody opens one through me."
		  self put: 0 size: 8 on: stream.
		  stream nextPutAll: (status copyFrom: 41 to: 48).
		  self put: 4096 size: 8 on: stream.
		  stream nextPutAll: (status copyFrom: 49 to: 56).
		  "atime, mtime, ctime: seconds and nanoseconds"
		  #( 65 113 97 ) do: [ :at |
			  stream nextPutAll: (status copyFrom: at to: at + 7).
			  self put: (status unsignedLongAt: at + 8 bigEndian: false) size: 8 on: stream ].
		  "btime, gen and data_version are not in the mask."
		  4 timesRepeat: [ self put: 0 size: 8 on: stream ] ]
]

{ #category : 'private' }
LPFileServer >> call: numbers with: anArray [
	"A system call: its number on x86_64 and on aarch64. Its result, or the negative number of
	the error."

	^ thread call: numbers with: anArray
]

{ #category : 'accessing' }
LPFileServer >> client: aGuestProcess [

	client := aGuestProcess
]

{ #category : 'running' }
LPFileServer >> close [

	process ifNil: [ ^ self ].
	process := nil.
	failure ifNil: [ failure := 'the machine has ended' ].
	mounted signal.
	queue nextPut: nil
]

{ #category : 'private' }
LPFileServer >> closeFid: aNumber [

	(fids removeKey: aNumber ifAbsent: [ ^ self ]) do: [ :each | each ifNotNil: [ self call: #( 3 57 ) with: { each } ] ]
]

{ #category : 'requests' }
LPFileServer >> clunk [

	self closeFid: self long.
	^ #[  ]
]

{ #category : 'requests' }
LPFileServer >> create [
	"lcreate: fid, name, flags, mode, gid. The fid becomes the new file, open."

	| fid name flags mode directory entry file |
	fid := self long.
	name := self name.
	flags := self long.
	mode := self long.
	self toChange.
	directory := self descriptorOf: fid.
	file := self call: #( 257 56 ) with: {
			        directory.
			        (self addressOf: name).
			        ((self openFlags: flags) bitOr: 8r100 + self noFollowFlag).
			        mode }.
	file < 0 ifTrue: [ ^ self refuse: file ].
	entry := self openEntry: name in: directory.
	entry < 0 ifTrue: [
		self call: #( 3 57 ) with: { file }.
		^ self refuse: entry ].
	self fid: fid put: entry.
	(fids at: fid) at: 2 put: file.
	^ (self qidOf: entry) , #[ 0 0 0 0 ]
]

{ #category : 'private' }
LPFileServer >> descriptorOf: aFid [

	^ (fids at: aFid ifAbsent: [ ^ self refuse: -9 ]) first
]

{ #category : 'private' }
LPFileServer >> directoryFlag [
	"O_DIRECTORY"

	^ isArm ifTrue: [ 8r40000 ] ifFalse: [ 8r200000 ]
]

{ #category : 'requests' }
LPFileServer >> extendedAttributes [
	"There are none: ENODATA would be for one of them, EOPNOTSUPP is for all."

	^ self refuse: -95
]

{ #category : 'private' }
LPFileServer >> fid: aNumber put: aDescriptor [

	self closeFid: aNumber.
	fids at: aNumber put: (Array with: aDescriptor with: nil)
]

{ #category : 'requests' }
LPFileServer >> flushRequest [
	"The request that it is about has been answered already."

	^ #[  ]
]

{ #category : 'requests' }
LPFileServer >> getLock [
	"Nobody else holds one: type 2, and the rest as it came."

	| fid |
	fid := self long.
	self skip: 1.
	^ #[ 2 ] , (message copyFrom: position to: message size)
]

{ #category : 'initialization' }
LPFileServer >> initialize [

	super initialize.
	readOnly := false.
	queue := SharedQueue new.
	fids := Dictionary new.
	strings := OrderedCollection new.
	limit := 65536.
	buffer := ByteArray newPinned: limit.
	mounted := Semaphore new.
	isArm := (Smalltalk vm getSystemAttribute: 1003) = 'aarch64'
]

{ #category : 'requests' }
LPFileServer >> link [
	"link: the fid of the directory, the fid of the file, a name"

	| directory file name |
	directory := self descriptorOf: self long.
	file := self descriptorOf: self long.
	name := self name.
	self toChange.
	"AT_SYMLINK_FOLLOW, of the link in /proc"
	^ self nothingOr: (self call: #( 265 37 ) with: {
				   -100.
				   (self addressOf: (self placeOf: file)).
				   directory.
				   (self addressOf: name).
				   16r400 })
]

{ #category : 'requests' }
LPFileServer >> lock [
	"The guest's kernel keeps its locks itself."

	^ #[ 0 ]
]

{ #category : 'private' }
LPFileServer >> long [

	position := position + 4.
	^ message unsignedLongAt: position - 4 bigEndian: false
]

{ #category : 'private' }
LPFileServer >> longLong [

	| low |
	low := self long.
	^ self long * 16r100000000 + low
]

{ #category : 'requests' }
LPFileServer >> makeDirectory [
	"mkdir: fid, name, mode, gid"

	| directory name result |
	directory := self descriptorOf: self long.
	name := self name.
	self toChange.
	result := self call: #( 258 34 ) with: {
			          directory.
			          (self addressOf: name).
			          self long }.
	result < 0 ifTrue: [ ^ self refuse: result ].
	^ self qidOfEntry: name in: directory
]

{ #category : 'requests' }
LPFileServer >> makeNode [
	"mknod: fid, name, mode, major, minor, gid. Regular files, pipes and sockets; no devices."

	| directory name mode result |
	directory := self descriptorOf: self long.
	name := self name.
	mode := self long.
	self toChange.
	(#( 0 8r100000 8r10000 8r140000 ) includes: (mode bitAnd: 8r170000)) ifFalse: [ ^ self refuse: -1 ].
	result := self call: #( 259 33 ) with: {
			          directory.
			          (self addressOf: name).
			          mode.
			          0 }.
	result < 0 ifTrue: [ ^ self refuse: result ].
	^ self qidOfEntry: name in: directory
]

{ #category : 'private' }
LPFileServer >> name [
	"A name of an entry of a directory, as bytes."

	| bytes |
	bytes := self string.
	(bytes isEmpty or: [ (bytes includes: $/ asInteger) or: [ (bytes includes: 0) or: [ bytes = '..' asByteArray or: [ bytes = '.' asByteArray ] ] ] ])
		ifTrue: [ self refuse: -2 ].
	(only notNil and: [ bytes ~= only ]) ifTrue: [ self refuse: -2 ].
	^ bytes
]

{ #category : 'writing' }
LPFileServer >> nextPutAll: aString from: aSymbol [
	"From the task in the guest: what its kernel asks me, or, as its error output, whether it
	has mounted me."

	aSymbol == #error ifFalse: [ ^ queue nextPut: aString ].
	(failure notNil or: [ aString = ('0' , String lf) ]) ifFalse: [
		failure := 'error ' , aString trimBoth , ' of the guest''s kernel' ].
	mounted signal
]

{ #category : 'private' }
LPFileServer >> noFollowFlag [
	"O_NOFOLLOW"

	^ isArm ifTrue: [ 8r100000 ] ifFalse: [ 8r400000 ]
]

{ #category : 'private' }
LPFileServer >> nothingOr: aResult [

	^ aResult < 0 ifTrue: [ self refuse: aResult ] ifFalse: [ #[  ] ]
]

{ #category : 'accessing' }
LPFileServer >> only: aStringOrNil [

	only := aStringOrNil ifNotNil: [ aStringOrNil utf8Encoded ]
]

{ #category : 'requests' }
LPFileServer >> open [
	"lopen: fid, flags"

	| fid flags entry kind file |
	fid := self long.
	flags := self long.
	entry := self descriptorOf: fid.
	((flags bitAnd: 3) > 0 or: [ (flags bitAnd: 8r1000) > 0 ]) ifTrue: [ self toChange ].
	"Nothing but files and directories: a pipe would have my thread wait."
	kind := (self statusOf: entry) unsignedShortAt: 29 bigEndian: false.
	(#( 8r100000 8r40000 ) includes: (kind bitAnd: 8r170000)) ifFalse: [ ^ self refuse: -6 ].
	file := self call: #( 257 56 ) with: {
			        -100.
			        (self addressOf: (self placeOf: entry)).
			        (self openFlags: flags).
			        0 }.
	file < 0 ifTrue: [ ^ self refuse: file ].
	(fids at: fid) second ifNotNil: [ :old | self call: #( 3 57 ) with: { old } ].
	(fids at: fid) at: 2 put: file.
	^ (self qidOf: entry) , #[ 0 0 0 0 ]
]

{ #category : 'private' }
LPFileServer >> openEntry: aName in: aDescriptor [
	"O_PATH | O_CLOEXEC | O_NOFOLLOW"

	^ self call: #( 257 56 ) with: {
			  aDescriptor.
			  (self addressOf: aName).
			  (8r12000000 bitOr: self noFollowFlag).
			  0 }
]

{ #category : 'private' }
LPFileServer >> openFlags: anInteger [
	"Of the guest's flags how to open, O_EXCL, O_TRUNC and O_APPEND, which have the same
	numbers everywhere, and O_CLOEXEC."

	^ (anInteger bitAnd: 8r3203) bitOr: 8r2000000
]

{ #category : 'private' }
LPFileServer >> openedOf: aFid [

	^ (fids at: aFid ifAbsent: [ ^ self refuse: -9 ]) second ifNil: [ self refuse: -9 ]
]

{ #category : 'private' }
LPFileServer >> placeOf: aDescriptor [
	"Where the host shows what a descriptor stands for."

	^ '/proc/self/fd/' , aDescriptor printString
]

{ #category : 'private' }
LPFileServer >> put: aNumber size: aSize on: aStream [

	0 to: aSize - 1 do: [ :index | aStream nextPut: ((aNumber bitShift: -8 * index) bitAnd: 255) ]
]

{ #category : 'private' }
LPFileServer >> qidFrom: aStatus [
	"What the guest tells files apart by: what it is, a number that changes with it, from the
	time of its last change, and its inode. Of a file with the number 0 nothing may be cached."

	| kind version |
	kind := (aStatus unsignedShortAt: 29 bigEndian: false) bitAnd: 8r170000.
	version := (aStatus unsignedLongAt: 113 bigEndian: false) * 1000003 + (aStatus unsignedLongAt: 121 bigEndian: false) bitAnd: 16rFFFFFFFF.
	^ ByteArray streamContents: [ :stream |
		  stream nextPut: (self qidKind: kind).
		  self put: (version max: 1) size: 4 on: stream.
		  stream nextPutAll: (aStatus copyFrom: 33 to: 40) ]
]

{ #category : 'private' }
LPFileServer >> qidKind: aMode [

	aMode = 8r40000 ifTrue: [ ^ 16r80 ].
	aMode = 8r120000 ifTrue: [ ^ 2 ].
	^ 0
]

{ #category : 'private' }
LPFileServer >> qidOf: aDescriptor [

	^ self qidFrom: (self statusOf: aDescriptor)
]

{ #category : 'private' }
LPFileServer >> qidOfEntry: aName in: aDirectory [

	| entry |
	entry := self openEntry: aName in: aDirectory.
	entry < 0 ifTrue: [ ^ self refuse: entry ].
	^ [ self qidOf: entry ] ensure: [ self call: #( 3 57 ) with: { entry } ]
]

{ #category : 'requests' }
LPFileServer >> read [
	"read: fid, offset, count"

	| file offset count result |
	file := self openedOf: self long.
	offset := self longLong.
	count := self long min: limit - 24.
	result := self call: #( 17 67 ) with: {
			          file.
			          (LPHostThread addressOf: buffer).
			          count.
			          offset }.
	result < 0 ifTrue: [ ^ self refuse: result ].
	^ ByteArray new: result + 4 streamContents: [ :stream |
		  self put: result size: 4 on: stream.
		  stream next: result putAll: buffer startingAt: 1 ]
]

{ #category : 'requests' }
LPFileServer >> readDirectory [
	"readdir: fid, offset, count. The offsets are those that the host gives its entries."

	| file offset count bytes there entries result |
	file := self openedOf: self long.
	offset := self longLong.
	count := self long min: limit - 24.
	result := self call: #( 8 62 ) with: {
			          file.
			          offset.
			          0 }.
	result < 0 ifTrue: [ ^ self refuse: result ].
	bytes := buffer.
	"linux_dirent64: inode 8, offset 8, length 2, type 1, name. What does not fit is asked for again."
	there := self call: #( 217 61 ) with: {
			         file.
			         (LPHostThread addressOf: bytes).
			         (count max: 1024) }.
	there < 0 ifTrue: [ ^ self refuse: there ].
	entries := ByteArray streamContents: [ :stream |
		           | at full |
		           at := 0.
		           full := false.
		           [ at < there and: [ full not ] ] whileTrue: [
			           | length type name |
			           length := bytes unsignedShortAt: at + 17 bigEndian: false.
			           type := bytes at: at + 19.
			           name := bytes copyFrom: at + 20 to: (bytes indexOf: 0 startingAt: at + 20) - 1.
			           full := stream position + 24 + name size > count.
			           (full or: [ only notNil and: [ name ~= only ] ]) ifFalse: [
				           stream
					           nextPut: (self qidKind: type * 4096);
					           nextPutAll: #[ 0 0 0 0 ];
					           nextPutAll: (bytes copyFrom: at + 1 to: at + 8);
					           nextPutAll: (bytes copyFrom: at + 9 to: at + 16);
					           nextPut: type.
				           self put: name size size: 2 on: stream.
				           stream nextPutAll: name ].
			           at := at + length ] ].
	^ ByteArray streamContents: [ :stream |
		  self put: entries size size: 4 on: stream.
		  stream nextPutAll: entries ]
]

{ #category : 'requests' }
LPFileServer >> readLink [

	| bytes count |
	bytes := ByteArray newPinned: 4096.
	count := self call: #( 267 78 ) with: {
			         (self descriptorOf: self long).
			         (self addressOf: '').
			         (LPHostThread addressOf: bytes).
			         bytes size }.
	count < 0 ifTrue: [ ^ self refuse: count ].
	^ ByteArray streamContents: [ :stream |
		  self put: count size: 2 on: stream.
		  stream nextPutAll: (bytes first: count) ]
]

{ #category : 'accessing' }
LPFileServer >> readOnly: aBoolean [

	readOnly := aBoolean
]

{ #category : 'private' }
LPFileServer >> refuse: aNegativeNumber [
	"End the request with this error of the host."

	^ LPFileServerError new
		  number: aNegativeNumber negated;
		  signal
]

{ #category : 'requests' }
LPFileServer >> remove [
	"An old request, which 9P2000.L does not need: as if it were not there."

	^ self refuse: -95
]

{ #category : 'requests' }
LPFileServer >> rename [
	"The same: the guest tries renameat first."

	^ self refuse: -95
]

{ #category : 'requests' }
LPFileServer >> renameAt [
	"renameat: a directory and a name, and another of each"

	| directory name other otherName |
	directory := self descriptorOf: self long.
	name := self name.
	other := self descriptorOf: self long.
	otherName := self name.
	self toChange.
	^ self nothingOr: (self call: #( 316 276 ) with: {
				   directory.
				   (self addressOf: name).
				   other.
				   (self addressOf: otherName).
				   0 })
]

{ #category : 'private' }
LPFileServer >> reply: aKind tag: aTag contents: someBytes [

	client type: (ByteArray new: someBytes size + 7 streamContents: [ :stream |
			 self put: someBytes size + 7 size: 4 on: stream.
			 stream nextPut: aKind.
			 self put: aTag size: 2 on: stream.
			 stream nextPutAll: someBytes ])
]

{ #category : 'running' }
LPFileServer >> serve [
	"The messages begin with their size, and arrive in pieces."

	| unread next |
	unread := ByteArray new: 0.
	[ (next := queue next) notNil ] whileTrue: [
		unread := unread , next asByteArray.
		[ unread size >= 7 and: [ unread size >= (unread unsignedLongAt: 1 bigEndian: false) ] ] whileTrue: [
			| size |
			size := (unread unsignedLongAt: 1 bigEndian: false) max: 7.
			self serve: (unread first: size).
			unread := unread allButFirst: size ] ]
]

{ #category : 'running' }
LPFileServer >> serve: bytes [

	| kind tag contents |
	message := bytes.
	kind := message at: 5.
	tag := message unsignedShortAt: 6 bigEndian: false.
	position := 8.
	contents := [ self perform: (self class requests at: kind ifAbsent: [ #remove ]) ]
		            on: Error
		            do: [ :error |
			            | number |
			            "A message that is not as it should be is an error of the guest: EINVAL."
			            number := (error isKindOf: LPFileServerError) ifTrue: [ error number ] ifFalse: [ 22 ].
			            ^ self
				              reply: 7
				              tag: tag
				              contents: (ByteArray streamContents: [ :stream | self put: number size: 4 on: stream ]) ].
	self reply: kind + 1 tag: tag contents: contents
]

{ #category : 'requests' }
LPFileServer >> setAttributes [
	"setattr: fid, which, mode, uid, gid, size, atime, mtime (seconds and nanoseconds)"

	| entry which mode uid gid size times place result |
	entry := self descriptorOf: self long.
	which := self long.
	mode := self long.
	uid := self long.
	gid := self long.
	size := self longLong.
	self toChange.
	place := self placeOf: entry.
	(which bitAnd: 1) > 0 ifTrue: [
		result := self call: #( 268 53 ) with: {
				          -100.
				          (self addressOf: place).
				          mode }.
		result < 0 ifTrue: [ ^ self refuse: result ] ].
	(which bitAnd: 6) > 0 ifTrue: [
		result := self call: #( 260 54 ) with: {
				          -100.
				          (self addressOf: place).
				          ((which bitAnd: 2) > 0 ifTrue: [ uid ] ifFalse: [ -1 ]).
				          ((which bitAnd: 4) > 0 ifTrue: [ gid ] ifFalse: [ -1 ]).
				          0 }.
		(result < 0 and: [ result ~= -1 ]) ifTrue: [ ^ self refuse: result ] ].
	(which bitAnd: 8) > 0 ifTrue: [
		result := self call: #( 76 45 ) with: {
				          (self addressOf: place).
				          size }.
		result < 0 ifTrue: [ ^ self refuse: result ] ].
	(which bitAnd: 16r30) > 0 ifTrue: [
		"Of each: the time that is given, now (UTIME_NOW), or as it is (UTIME_OMIT)"
		times := ByteArray streamContents: [ :stream |
			         #( #( 16r10 16r80 ) #( 16r20 16r100 ) ) do: [ :each |
				         | seconds nanoseconds |
				         seconds := self longLong.
				         nanoseconds := self longLong.
				         (which bitAnd: each first) = 0
					         ifTrue: [ nanoseconds := 16r3FFFFFFE ]
					         ifFalse: [ (which bitAnd: each second) = 0 ifTrue: [ nanoseconds := 16r3FFFFFFF ] ].
				         self put: seconds size: 8 on: stream.
				         self put: nanoseconds size: 8 on: stream ] ].
		result := self call: #( 280 88 ) with: {
				          -100.
				          (self addressOf: place).
				          (self addressOf: times).
				          0 }.
		result < 0 ifTrue: [ ^ self refuse: result ] ].
	^ #[  ]
]

{ #category : 'initialization' }
LPFileServer >> setPath: aPath [

	path := aPath.
	process := [
	           thread := LPHostThread started.
	           [ self serve ] ensure: [
		           fids keys do: [ :each | self closeFid: each ].
		           thread release ] ] forkAt: Processor userSchedulingPriority named: 'files of ' , aPath
]

{ #category : 'private' }
LPFileServer >> skip: aNumber [

	position := position + aNumber
]

{ #category : 'requests' }
LPFileServer >> statfs [
	"Of struct statfs, the same on both architectures: type, bsize, blocks, bfree, bavail,
	files, ffree, fsid, namelen, each in 8 bytes."

	| status result |
	status := ByteArray newPinned: 120.
	result := self call: #( 138 44 ) with: {
			          (self descriptorOf: self long).
			          (LPHostThread addressOf: status) }.
	result < 0 ifTrue: [ ^ self refuse: result ].
	^ ByteArray streamContents: [ :stream |
		  self put: 16r01021997 size: 4 on: stream.
		  stream
			  nextPutAll: (status copyFrom: 9 to: 12);
			  nextPutAll: (status copyFrom: 17 to: 64);
			  nextPutAll: (status copyFrom: 65 to: 68) ]
]

{ #category : 'private' }
LPFileServer >> statusOf: aDescriptor [
	"struct statx: size and place of everything in it are the same on all architectures."

	| status result |
	status := ByteArray newPinned: 256.
	"AT_EMPTY_PATH | AT_NO_AUTOMOUNT, STATX_BASIC_STATS"
	result := self call: #( 332 291 ) with: {
			          aDescriptor.
			          (self addressOf: '').
			          16r1800.
			          16r7FF.
			          (LPHostThread addressOf: status) }.
	result < 0 ifTrue: [ ^ self refuse: result ].
	^ status
]

{ #category : 'private' }
LPFileServer >> string [

	| size |
	size := message unsignedShortAt: position bigEndian: false.
	position := position + 2 + size.
	^ message copyFrom: position - size to: position - 1
]

{ #category : 'requests' }
LPFileServer >> symlink [
	"symlink: fid, name, target, gid"

	| directory name result |
	directory := self descriptorOf: self long.
	name := self name.
	self toChange.
	result := self call: #( 266 36 ) with: {
			          (self addressOf: self string).
			          directory.
			          (self addressOf: name) }.
	result < 0 ifTrue: [ ^ self refuse: result ].
	^ self qidOfEntry: name in: directory
]

{ #category : 'requests' }
LPFileServer >> sync [

	^ self nothingOr: (self call: #( 74 82 ) with: { (self openedOf: self long) })
]

{ #category : 'private' }
LPFileServer >> toChange [
	"The request changes something: EROFS when it must not."

	readOnly ifTrue: [ self refuse: -30 ]
]

{ #category : 'requests' }
LPFileServer >> unlinkAt [
	"unlinkat: fid, name, flags (AT_REMOVEDIR)"

	| directory name |
	directory := self descriptorOf: self long.
	name := self name.
	self toChange.
	^ self nothingOr: (self call: #( 263 35 ) with: {
				   directory.
				   (self addressOf: name).
				   (self long bitAnd: 16r200) })
]

{ #category : 'requests' }
LPFileServer >> version [

	limit := limit min: self long.
	^ ByteArray streamContents: [ :stream |
		  self put: limit size: 4 on: stream.
		  self put: 8 size: 2 on: stream.
		  stream nextPutAll: '9P2000.L' asByteArray ]
]

{ #category : 'running' }
LPFileServer >> waitMounted [
	"Wait until the guest has mounted me or could not. Answer nil, or why not."

	mounted wait.
	mounted signal.
	^ failure
]

{ #category : 'requests' }
LPFileServer >> walk [
	"walk: fid, new fid, a count, and so many names. No name stands for the same file."

	| fid other count descriptor qids |
	fid := self long.
	other := self long.
	count := message unsignedShortAt: position bigEndian: false.
	self skip: 2.
	descriptor := self call: #( 257 56 ) with: {
			              (self descriptorOf: fid).
			              (self addressOf: '.').
			              8r12000000.
			              0 }.
	"Of a file there is no '.': the descriptor itself is copied."
	descriptor < 0 ifTrue: [ descriptor := self call: #( 32 23 ) with: { (self descriptorOf: fid) } ].
	descriptor < 0 ifTrue: [ ^ self refuse: descriptor ].
	qids := OrderedCollection new.
	1 to: count do: [ :index |
		| next |
		next := [ self openEntry: self name in: descriptor ] on: LPFileServerError do: [ :error | error return: error number negated ].
		next < 0 ifTrue: [
			self call: #( 3 57 ) with: { descriptor }.
			qids ifEmpty: [ ^ self refuse: next ].
			"The new fid is not taken when a later name is not there."
			^ self qids: qids ].
		self call: #( 3 57 ) with: { descriptor }.
		descriptor := next.
		qids add: (self qidOf: descriptor) ].
	self fid: other put: descriptor.
	^ self qids: qids
]

{ #category : 'private' }
LPFileServer >> qids: aCollection [

	^ ByteArray streamContents: [ :stream |
		  self put: aCollection size size: 2 on: stream.
		  aCollection do: [ :each | stream nextPutAll: each ] ]
]

{ #category : 'requests' }
LPFileServer >> write [
	"write: fid, offset, count, bytes"

	| file offset count result |
	file := self openedOf: self long.
	offset := self longLong.
	count := self long.
	count > buffer size ifTrue: [ ^ self refuse: -22 ].
	buffer replaceFrom: 1 to: count with: message startingAt: position.
	result := self call: #( 18 68 ) with: {
			          file.
			          (LPHostThread addressOf: buffer).
			          count.
			          offset }.
	result < 0 ifTrue: [ ^ self refuse: result ].
	^ ByteArray streamContents: [ :stream | self put: result size: 4 on: stream ]
]
