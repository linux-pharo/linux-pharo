"
I am a disk of a machine: what arch/pharo's driver (arch/pharo/kernel/disk.c) talks to, kept in one file of the host. The file is the disk, byte for byte, so the host's own tools make, check and read it.

	machine addDisk: (LPDisk onFile: 'disk.img')

The kernel's first disk is /dev/pda, the second /dev/pdb.

My promise is that of a real disk with a cache. What was written is there for whoever reads it next, and it may be lost, all or any part of it, when the power fails, until flush has answered. Then it is on the host's disk, as far as the host's fsync goes. A file system that asks for flushes in the right places can be repaired after that; the kernel does ask, because the driver says that there is a cache.

A request is done when I answer, and the image waits for the host that long.

Nothing here keeps two machines from using one file. tools/boot locks it.

- file: the handle of the open file, as class File knows it.
- sectors: how many blocks of 512 bytes I have. What the file holds after the last whole one is not used.
- isReadOnly: whether the kernel may only read me.
"
Class {
	#name : 'LPDisk',
	#superclass : 'Object',
	#instVars : [
		'path',
		'file',
		'sectors',
		'isReadOnly'
	],
	#category : 'LinuxPharo-Kernel',
	#package : 'LinuxPharo-Kernel'
}

{ #category : 'instance creation' }
LPDisk class >> onFile: aPath [
	"The file has to be there: its size is mine. One that may not be written is a disk that
	can only be read."

	^ self new
		  openOn: aPath;
		  yourself
]

{ #category : 'initialization' }
LPDisk >> close [

	file ifNil: [ ^ self ].
	File close: file.
	file := nil
]

{ #category : 'requests' }
LPDisk >> flush [
	"What was written before is on the host's disk when I answer. Two steps: out of the VM's
	own buffer, and out of the host's."

	isReadOnly ifTrue: [ ^ self ].
	File flush: file.
	File sync: file
]

{ #category : 'testing' }
LPDisk >> isReadOnly [

	^ isReadOnly
]

{ #category : 'initialization' }
LPDisk >> openOn: aPath [

	path := aPath.
	"To open a file for writing would make one."
	(File exists: path) ifFalse: [ ^ self error: 'There is no disk ' , path ].
	isReadOnly := (File isWritable: path) not.
	file := File open: (File encodePathString: path) writable: isReadOnly not.
	file ifNil: [ ^ self error: 'The disk ' , path , ' cannot be opened' ].
	sectors := (File sizeOf: file) // 512
]

{ #category : 'printing' }
LPDisk >> printOn: aStream [

	super printOn: aStream.
	aStream
		nextPut: $(;
		print: path;
		nextPut: $)
]

{ #category : 'requests' }
LPDisk >> read: aCount from: aSector into: aByteArray startingAt: anIndex [
	"aCount is in bytes."

	self seek: aSector toMove: aCount.
	(File read: file into: aByteArray startingAt: anIndex count: aCount) = aCount ifFalse: [
		self error: 'The host''s file is shorter than it was' ]
]

{ #category : 'accessing' }
LPDisk >> sectors [

	^ sectors
]

{ #category : 'private' }
LPDisk >> seek: aSector toMove: aCount [

	aSector * 512 + aCount <= (sectors * 512) ifFalse: [ self error: 'Beyond the end of the disk' ].
	File setPosition: file to: aSector * 512
]

{ #category : 'requests' }
LPDisk >> write: aCount to: aSector from: aByteArray startingAt: anIndex [
	"aCount is in bytes."

	isReadOnly ifTrue: [ ^ self error: 'The disk is read only' ].
	self seek: aSector toMove: aCount.
	(File write: file from: aByteArray startingAt: anIndex count: aCount) = aCount ifFalse: [
		self error: 'The host did not take all of it' ]
]
