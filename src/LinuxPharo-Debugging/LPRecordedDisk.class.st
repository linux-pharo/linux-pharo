"
I am a disk that writes down what the kernel does to it: every write with its bytes, and every flush, in the order they came. From the record any moment can be made again at which the power might have failed, with any part of what was not flushed by then lost. checks/disk does that and looks whether the file system can be repaired.

	LPRecordedDisk onFile: 'disk.img' number: 0 record: aBinaryStream

Several disks can share one record; number says which of them an entry is about.

An entry is 20 bytes, all numbers little-endian, and then the bytes that were written:
	4 bytes: 1 for a write, 2 for a flush
	4 bytes: the number of the disk
	8 bytes: the first sector
	4 bytes: how many bytes follow

The real file is written as well, so the kernel reads what it wrote.
"
Class {
	#name : 'LPRecordedDisk',
	#superclass : 'LPDisk',
	#instVars : [
		'number',
		'record'
	],
	#category : 'LinuxPharo-Debugging',
	#package : 'LinuxPharo-Debugging'
}

{ #category : 'instance creation' }
LPRecordedDisk class >> onFile: aPath number: anInteger record: aBinaryStream [

	^ (self onFile: aPath)
		  number: anInteger record: aBinaryStream;
		  yourself
]

{ #category : 'requests' }
LPRecordedDisk >> flush [

	super flush.
	self record: 2 sector: 0 count: 0
]

{ #category : 'initialization' }
LPRecordedDisk >> number: anInteger record: aBinaryStream [

	number := anInteger.
	record := aBinaryStream
]

{ #category : 'private' }
LPRecordedDisk >> record: aKind sector: aSector count: aCount [

	| entry |
	entry := ByteArray new: 20.
	entry
		uint32AtOffset: 0 put: aKind;
		uint32AtOffset: 4 put: number;
		uint64AtOffset: 8 put: aSector;
		uint32AtOffset: 16 put: aCount.
	record nextPutAll: entry
]

{ #category : 'requests' }
LPRecordedDisk >> write: aCount to: aSector from: aByteArray startingAt: anIndex [

	super write: aCount to: aSector from: aByteArray startingAt: anIndex.
	self record: 1 sector: aSector count: aCount.
	record nextPutAll: (aByteArray copyFrom: anIndex to: anIndex + aCount - 1)
]
