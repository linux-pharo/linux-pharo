"
I am a stand-in for the kernel whose programs can open files: those of the computer the image runs on, by the same names. A compiler needs no more than that. With me a program can be tried, and looked at in Pharo's debugger when it stops, in the time it takes to translate it, without booting a kernel.

	kernel := LPFakeKernelWithFiles newWithMemory: 256 * 1024 * 1024.
	kernel load: 'cc1' asFileReference binaryReadStream upToEnd.
	kernel run: #( 'cc1' '-quiet' '/tmp/hello.i' '-o' '/tmp/hello.s' ) environment: #(  )

I keep a file that is open as its contents and a position. A file that was opened for writing is written out when it is closed or when the program ends. Of a file's status I answer its size and whether it is a directory.
"
Class {
	#name : 'LPFakeKernelWithFiles',
	#superclass : 'LPFakeKernel',
	#instVars : [
		'files'
	],
	#category : 'LinuxPharo-User',
	#package : 'LinuxPharo-User'
}

{ #category : 'files' }
LPFakeKernelWithFiles >> close: aDescriptor [

	| file |
	file := self files removeKey: aDescriptor ifAbsent: [ "EBADF" ^ self error: 9 ].
	self writeOut: file.
	^ 0
]

{ #category : 'files' }
LPFakeKernelWithFiles >> files [
	"Descriptor -> an Association of the name and a stream on the contents. The stream can
	be written when the file was opened for writing."

	^ files ifNil: [ files := Dictionary new ]
]

{ #category : 'files' }
LPFakeKernelWithFiles >> fillStatusOf: aFileReference at: anAddress [
	"struct statx: the mode and the size, and a number for the inode, by which a program sees
	that two names are one file."

	memory from: anAddress + 1 to: anAddress + 256 put: 0.
	memory
		uint32AtOffset: anAddress put: 16r7FF;
		uint32AtOffset: anAddress + 4 put: 4096;
		uint32AtOffset: anAddress + 16 put: 1;
		uint16AtOffset: anAddress + 28 put: (aFileReference isDirectory
				 ifTrue: [ 8r040755 ]
				 ifFalse: [ 8r100644 ]);
		uint32AtOffset: anAddress + 32 put: (aFileReference fullName hash bitAnd: 16rFFFFFFF);
		uint32AtOffset: anAddress + 40 put: aFileReference size.
	^ 0
]

{ #category : 'files' }
LPFakeKernelWithFiles >> nameAt: anAddress [

	| end |
	end := anAddress.
	[ (memory at: end + 1) = 0 ] whileFalse: [ end := end + 1 ].
	^ (memory copyFrom: anAddress + 1 to: end) utf8Decoded
]

{ #category : 'files' }
LPFakeKernelWithFiles >> open: aName flags: flags [
	"O_ACCMODE is 3, O_CREAT 8r100 and O_TRUNC 8r1000 in the generic numbers."

	| reference writes descriptor stream |
	reference := aName asFileReference.
	writes := (flags bitAnd: 3) ~= 0.
	(reference exists or: [ writes and: [ (flags bitAnd: 8r100) ~= 0 ] ]) ifFalse: [ "ENOENT" ^ self error: 2 ].
	(writes and: [ reference isDirectory ]) ifTrue: [ "EISDIR" ^ self error: 21 ].
	stream := writes
		          ifFalse: [
			          (reference isDirectory
				           ifTrue: [ #[  ] ]
				           ifFalse: [ reference binaryReadStreamDo: [ :file | file upToEnd ] ]) readStream ]
		          ifTrue: [ ReadWriteStream on: (ByteArray new: 65536) ].
	(writes and: [ reference exists and: [ (flags bitAnd: 8r1000) = 0 ] ]) ifTrue: [
		stream nextPutAll: (reference binaryReadStreamDo: [ :file | file upToEnd ]); reset ].
	descriptor := 3.
	[ self files includesKey: descriptor ] whileTrue: [ descriptor := descriptor + 1 ].
	self files at: descriptor put: reference -> stream.
	^ descriptor
]

{ #category : 'files' }
LPFakeKernelWithFiles >> read: aDescriptor to: anAddress size: aSize [

	| bytes |
	aDescriptor = 0 ifTrue: [ ^ 0 ].
	bytes := (self files at: aDescriptor ifAbsent: [ "EBADF" ^ self error: 9 ]) value next: aSize.
	memory replaceFrom: anAddress + 1 to: anAddress + bytes size with: bytes startingAt: 1.
	^ bytes size
]

{ #category : 'files' }
LPFakeKernelWithFiles >> readVector: aDescriptor to: anAddress count: aCount [

	| total |
	total := 0.
	0 to: aCount - 1 do: [ :index |
		| size result |
		size := memory uint32AtOffset: anAddress + (index * 8) + 4.
		result := self read: aDescriptor to: (memory uint32AtOffset: anAddress + (index * 8)) size: size.
		result > 16r7FFFFFFF ifTrue: [ ^ result ].
		total := total + result.
		result < size ifTrue: [ ^ total ] ].
	^ total
]

{ #category : 'running' }
LPFakeKernelWithFiles >> run: arguments environment: environment [

	^ [ super run: arguments environment: environment ] ensure: [ self files keys do: [ :each | self close: each ] ]
]

{ #category : 'files' }
LPFakeKernelWithFiles >> seek: aDescriptor by: anOffset from: aWhence answerAt: anAddress [
	"_llseek: the offset has 64 bits, and so does the answer."

	| stream position |
	stream := (self files at: aDescriptor ifAbsent: [
		           "ESPIPE for the console, EBADF"
		           ^ self error: (aDescriptor < 3 ifTrue: [ 29 ] ifFalse: [ 9 ]) ]) value.
	position := anOffset >= (1 bitShift: 63)
		            ifTrue: [ anOffset - (1 bitShift: 64) ]
		            ifFalse: [ anOffset ].
	aWhence = 1 ifTrue: [ position := position + stream position ].
	aWhence = 2 ifTrue: [ position := position + stream contents size ].
	position < 0 ifTrue: [ "EINVAL" ^ self error: 22 ].
	position > stream contents size ifTrue: [
		"The bytes between the end and what is written there are zeros."
		(stream isKindOf: ReadWriteStream) ifFalse: [ ^ self error: 22 ].
		stream
			setToEnd;
			nextPutAll: (ByteArray new: position - stream contents size) ].
	stream position: position.
	memory
		uint32AtOffset: anAddress put: position;
		uint32AtOffset: anAddress + 4 put: 0.
	^ 0
]

{ #category : 'system calls' }
LPFakeKernelWithFiles >> syscall: aNumber with: arguments [
	"The numbers are those of the kernel's generic table for 32 bits."

	"unlinkat"
	aNumber = 35 ifTrue: [
		| reference |
		reference := (self nameAt: arguments second) asFileReference.
		reference exists ifFalse: [ ^ self error: 2 ].
		reference delete.
		^ 0 ].
	"faccessat"
	aNumber = 48 ifTrue: [ ^ (self nameAt: arguments second) asFileReference exists ifTrue: [ 0 ] ifFalse: [ self error: 2 ] ].
	aNumber = 56 ifTrue: [ ^ self open: (self nameAt: arguments second) flags: arguments third ].
	aNumber = 57 ifTrue: [ ^ self close: arguments first ].
	"fcntl: F_GETFL is 3, and a file that can be written is open for both here (O_RDWR is 2)"
	aNumber = 25 ifTrue: [
		^ (arguments second = 3 and: [
			   ((self files at: arguments first ifAbsent: [ ^ self error: 9 ]) value isKindOf: ReadWriteStream) ])
			  ifTrue: [ 2 ]
			  ifFalse: [ 0 ] ].
	"rt_sigaction and rt_sigprocmask: nothing to remember"
	(#( 134 135 ) includes: aNumber) ifTrue: [ ^ 0 ].
	aNumber = 62 ifTrue: [
		^ self
			  seek: arguments first
			  by: (arguments second bitShift: 32) + arguments third
			  from: arguments fifth
			  answerAt: arguments fourth ].
	aNumber = 63 ifTrue: [ ^ self read: arguments first to: arguments second size: arguments third ].
	aNumber = 65 ifTrue: [ ^ self readVector: arguments first to: arguments second count: arguments third ].
	"statx: of a name, or of an open file when the name is empty"
	aNumber = 291 ifTrue: [
		| name reference |
		name := self nameAt: arguments second.
		reference := name isEmpty
			             ifFalse: [ name asFileReference ]
			             ifTrue: [
				             arguments first < 3 ifTrue: [
					             memory from: arguments fifth + 1 to: arguments fifth + 256 put: 0.
					             memory uint16AtOffset: arguments fifth + 28 put: 8r020620.
					             ^ 0 ].
				             (self files at: arguments first ifAbsent: [ ^ self error: 9 ]) key ].
		reference exists ifFalse: [ ^ self error: 2 ].
		^ self fillStatusOf: reference at: arguments fifth ].
	^ super syscall: aNumber with: arguments
]

{ #category : 'system calls' }
LPFakeKernelWithFiles >> write: aDescriptor from: anAddress size: aSize [

	| stream |
	aDescriptor < 3 ifTrue: [ ^ super write: aDescriptor from: anAddress size: aSize ].
	stream := (self files at: aDescriptor ifAbsent: [ "EBADF" ^ self error: 9 ]) value.
	stream nextPutAll: (memory copyFrom: anAddress + 1 to: anAddress + aSize).
	^ aSize
]

{ #category : 'files' }
LPFakeKernelWithFiles >> writeOut: anAssociation [

	(anAssociation value isKindOf: ReadWriteStream) ifFalse: [ ^ self ].
	anAssociation key
		ensureDelete;
		binaryWriteStreamDo: [ :file | file nextPutAll: anAssociation value contents ]
]
