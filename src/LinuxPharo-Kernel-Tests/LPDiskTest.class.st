"
I check LPDisk and LPComputer without a kernel: what a disk keeps, what it refuses, what is left after a restart, and what the machine says about itself.
"
Class {
	#name : 'LPDiskTest',
	#superclass : 'TestCase',
	#instVars : [
		'path',
		'disk'
	],
	#category : 'LinuxPharo-Kernel-Tests',
	#package : 'LinuxPharo-Kernel-Tests'
}

{ #category : 'helpers' }
LPDiskTest >> computer: aCommandLine [

	^ LPComputer new
		  kernel: LPRestartingKernel;
		  commandLine: aCommandLine;
		  output: (WriteStream on: String new);
		  addDisk: disk;
		  yourself
]

{ #category : 'running' }
LPDiskTest >> setUp [
	"A disk of four sectors and a half: the half cannot be used."

	super setUp.
	path := (FileLocator temp / ('lp-disk-' , UUID new asString36)) fullName.
	path asFileReference binaryWriteStreamDo: [ :stream | stream nextPutAll: (ByteArray new: 2304) ].
	disk := LPDisk onFile: path
]

{ #category : 'running' }
LPDiskTest >> tearDown [

	disk close.
	path asFileReference ensureDelete.
	super tearDown
]

{ #category : 'tests' }
LPDiskTest >> testBeyondTheEnd [

	| bytes |
	bytes := ByteArray new: 1024.
	self should: [ disk read: 1024 from: 3 into: bytes startingAt: 1 ] raise: Error.
	self should: [ disk write: 512 to: 4 from: bytes startingAt: 1 ] raise: Error.
	self assert: path asFileReference size equals: 2304
]

{ #category : 'tests' }
LPDiskTest >> testConfiguration [

	| machine |
	machine := LPRestartingKernel new.
	machine addDisk: disk.
	self assert: (machine fn_pharo_host_disk_config: 0 _: 64 _: 16) equals: 16.
	self assert: (machine memory uint64AtOffset: 64) equals: 4.
	self assert: (machine memory uint32AtOffset: 72) equals: 0.
	self assert: (machine fn_pharo_host_disk_config: 1 _: 64 _: 16) equals: 0
]

{ #category : 'tests' }
LPDiskTest >> testDate [

	| nanoseconds |
	nanoseconds := LPRestartingKernel new fn_pharo_host_date_ns.
	self assert: (nanoseconds // 1000000000 - DateAndTime now asUnixTime) abs <= 2
]

{ #category : 'tests' }
LPDiskTest >> testDescription [
	"Cut to the size, and always ended."

	| machine |
	machine := LPRestartingKernel new.
	machine fn_pharo_host_describe: 0 _: 64 _: 6.
	self assert: (machine memory copyFrom: 65 to: 70) equals: 'Pharo' asByteArray , #[ 0 ].
	machine fn_pharo_host_describe: 0 _: 64 _: 64.
	self deny: ((machine memory copyFrom: 65 to: 128) includes: 10)
]

{ #category : 'tests' }
LPDiskTest >> testFlushedBytesAreInTheFile [

	disk write: 1024 to: 1 from: ((1 to: 1100) collect: [ :each | each \\ 251 ]) asByteArray startingAt: 11.
	disk flush.
	path asFileReference binaryReadStreamDo: [ :stream |
		| all |
		all := stream upToEnd.
		self assert: all size equals: 2304.
		self assert: (all at: 512) equals: 0.
		self assert: (all at: 513) equals: 11.
		self assert: (all at: 1536) equals: 1034 \\ 251.
		self assert: (all at: 1537) equals: 0 ]
]

{ #category : 'tests' }
LPDiskTest >> testKernelHearsOfAnError [
	"-EIO, and the machine goes on."

	| machine |
	machine := LPRestartingKernel new.
	machine output: (WriteStream on: String new).
	machine addDisk: disk.
	self assert: (machine fn_pharo_host_disk_read: 0 _: 9 _: 0 _: 512) equals: 16rFFFFFFFB.
	self assert: (machine fn_pharo_host_disk_read: 0 _: 3 _: 0 _: 512) equals: 0
]

{ #category : 'tests' }
LPDiskTest >> testNoSuchFile [

	self should: [ LPDisk onFile: path , '-none' ] raise: Error.
	self deny: (path , '-none') asFileReference exists
]

{ #category : 'tests' }
LPDiskTest >> testPowerOff [

	| computer |
	computer := self computer: 'then poweroff'.
	self assert: computer powerOn equals: 0.
	self assert: computer machine output contents equals: 'then poweroff 1;then poweroff 2;then poweroff 3;'
]

{ #category : 'tests' }
LPDiskTest >> testReadWhatWasWritten [
	"Before any flush."

	| bytes |
	disk write: 512 to: 2 from: (ByteArray new: 512 withAll: 7) startingAt: 1.
	bytes := ByteArray new: 1100.
	disk read: 1024 from: 1 into: bytes startingAt: 21.
	self assert: (bytes occurrencesOf: 7) equals: 512.
	self assert: (bytes at: 20 + 513) equals: 7
]

{ #category : 'tests' }
LPDiskTest >> testStopWithAnError [

	| computer notes |
	computer := self computer: 'then fail'.
	notes := OrderedCollection new.
	self assert: (computer powerOnWithNotesTo: [ :line | notes add: line ]) equals: 1.
	self assert: (notes first includesSubstring: 'no init found').
	self assert: (notes includes: '  in start_kernel')
]
