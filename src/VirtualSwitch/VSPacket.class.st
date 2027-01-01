"
I am one Ethernet frame on its way through a switch: its bytes, and the port it came in by.

The fields of its headers are read from the bytes when a rule asks for them. Hardware addresses are integers of 48 bits, the first byte highest; Internet addresses are integers of 32 bits. A field that this frame does not have is nil: the Internet fields of anything but IPv4, the ports of anything but TCP and UDP and of every fragment but the first.

Several ports may hold the same bytes. Whoever wants to change them changes a copy.
"
Class {
	#name : 'VSPacket',
	#superclass : 'Object',
	#instVars : [
		'bytes',
		'inPort'
	],
	#category : 'VirtualSwitch',
	#package : 'VirtualSwitch'
}

{ #category : 'instance creation' }
VSPacket class >> bytes: aByteArray from: aPort [

	^ self new setBytes: aByteArray inPort: aPort
]

{ #category : 'converting' }
VSPacket class >> hardwareAddress: aString [
	"The integer for an address written as 02:00:00:00:00:01"

	^ (aString substrings: ':') inject: 0 into: [ :sum :each |
		  (sum bitShift: 8) + (Integer readFrom: each base: 16) ]
]

{ #category : 'converting' }
VSPacket class >> internetAddress: aString [
	"The integer for an address written as 10.0.0.1"

	^ (aString substrings: '.') inject: 0 into: [ :sum :each | (sum bitShift: 8) + each asInteger ]
]

{ #category : 'converting' }
VSPacket class >> printHardwareAddress: anInteger [

	^ String streamContents: [ :stream |
		  6 to: 1 by: -1 do: [ :index |
			  stream nextPutAll:
				  ((anInteger byteAt: index) printPaddedWith: $0 to: 2 base: 16) asLowercase.
			  index > 1 ifTrue: [ stream nextPut: $: ] ] ]
]

{ #category : 'converting' }
VSPacket class >> printInternetAddress: anInteger [

	^ '.' join: ((4 to: 1 by: -1) collect: [ :index | (anInteger byteAt: index) printString ])
]

{ #category : 'accessing' }
VSPacket >> bytes [

	^ bytes
]

{ #category : 'fields' }
VSPacket >> destination [
	"The hardware address the frame is for"

	^ self hardwareAddressAt: 1
]

{ #category : 'fields' }
VSPacket >> destinationAddress [

	^ self isInternet ifTrue: [ self wordAt: 31 ]
]

{ #category : 'fields' }
VSPacket >> destinationPort [

	^ self transportAt: 2
]

{ #category : 'fields' }
VSPacket >> etherType [

	^ self shortAt: 13
]

{ #category : 'private' }
VSPacket >> hardwareAddressAt: anIndex [

	^ ((self shortAt: anIndex) bitShift: 32) + (self wordAt: anIndex + 2)
]

{ #category : 'fields' }
VSPacket >> inPort [

	^ inPort
]

{ #category : 'testing' }
VSPacket >> isInternet [
	"IPv4, with a whole header"

	^ self etherType = 16r0800 and: [ bytes size >= 34 ]
]

{ #category : 'testing' }
VSPacket >> isWellFormed [
	"Is the header of Ethernet there?"

	^ bytes size >= 14
]

{ #category : 'fields' }
VSPacket >> protocol [
	"1 for ICMP, 6 for TCP, 17 for UDP"

	^ self isInternet ifTrue: [ bytes at: 24 ]
]

{ #category : 'initialization' }
VSPacket >> setBytes: aByteArray inPort: aPort [

	bytes := aByteArray.
	inPort := aPort
]

{ #category : 'private' }
VSPacket >> shortAt: anIndex [

	^ ((bytes at: anIndex) bitShift: 8) + (bytes at: anIndex + 1)
]

{ #category : 'accessing' }
VSPacket >> size [

	^ bytes size
]

{ #category : 'fields' }
VSPacket >> source [
	"The hardware address the frame comes from"

	^ self hardwareAddressAt: 7
]

{ #category : 'fields' }
VSPacket >> sourceAddress [

	^ self isInternet ifTrue: [ self wordAt: 27 ]
]

{ #category : 'fields' }
VSPacket >> sourcePort [

	^ self transportAt: 0
]

{ #category : 'private' }
VSPacket >> transportAt: anOffset [
	"Two bytes of the header behind the Internet header, of TCP and UDP"

	| index |
	self isInternet ifFalse: [ ^ nil ].
	((bytes at: 24) = 6 or: [ (bytes at: 24) = 17 ]) ifFalse: [ ^ nil ].
	((self shortAt: 21) bitAnd: 16r1FFF) = 0 ifFalse: [ ^ nil ].
	index := 15 + (((bytes at: 15) bitAnd: 15) * 4) + anOffset.
	^ index < bytes size ifTrue: [ self shortAt: index ]
]

{ #category : 'private' }
VSPacket >> wordAt: anIndex [

	^ ((self shortAt: anIndex) bitShift: 16) + (self shortAt: anIndex + 2)
]
