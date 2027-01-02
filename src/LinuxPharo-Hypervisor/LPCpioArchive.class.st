"
I write a cpio archive in the format that Linux unpacks as a root file system (""newc"", see Documentation/driver-api/early-userspace/buffer-format.rst). The kernel takes several archives one after the other, each starting at a multiple of four bytes, and a later file replaces an earlier one of the same name. So a few files are added to somebody's initramfs by putting my bytes behind it.

	base padTo: 4, (LPCpioArchive new
		addFile: 'etc/motd' contents: 'hello' asByteArray;
		contents)
"
Class {
	#name : 'LPCpioArchive',
	#superclass : 'Object',
	#instVars : [
		'stream',
		'inode'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'private' }
LPCpioArchive >> add: aName mode: aMode major: aMajor minor: aMinor contents: someBytes [

	| name |
	name := aName utf8Encoded , #[ 0 ].
	inode := inode + 1.
	stream nextPutAll: '070701' asByteArray.
	{ inode. aMode. 0. 0. 1. 0. someBytes size. 0. 0. aMajor. aMinor. name size. 0 } do: [ :each |
		stream nextPutAll: ((each printStringBase: 16 length: 8 padded: true) asByteArray) ].
	stream nextPutAll: name.
	self pad.
	stream nextPutAll: someBytes.
	self pad
]

{ #category : 'adding' }
LPCpioArchive >> addCharacterDevice: aName major: aMajor minor: aMinor [

	self add: aName mode: 8r20666 major: aMajor minor: aMinor contents: #[  ]
]

{ #category : 'adding' }
LPCpioArchive >> addDirectory: aName [

	self add: aName mode: 8r40755 major: 0 minor: 0 contents: #[  ]
]

{ #category : 'adding' }
LPCpioArchive >> addExecutable: aName contents: someBytes [

	self add: aName mode: 8r100755 major: 0 minor: 0 contents: someBytes
]

{ #category : 'adding' }
LPCpioArchive >> addFile: aName contents: someBytes [

	self add: aName mode: 8r100644 major: 0 minor: 0 contents: someBytes
]

{ #category : 'accessing' }
LPCpioArchive >> contents [
	"The archive, with the entry that ends it. Nothing can be added afterwards."

	self add: 'TRAILER!!!' mode: 0 major: 0 minor: 0 contents: #[  ].
	^ stream contents
]

{ #category : 'initialization' }
LPCpioArchive >> initialize [

	super initialize.
	stream := WriteStream on: (ByteArray new: 1024).
	inode := 0
]

{ #category : 'private' }
LPCpioArchive >> pad [

	[ stream position \\ 4 = 0 ] whileFalse: [ stream nextPut: 0 ]
]
