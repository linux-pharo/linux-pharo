"
I check the machine's memcpy, memmove and memset against the C functions they stand for, written here byte by byte as lib/string.c has them.

The memory is a small ByteArray without a program: these functions need nothing else of a machine.
"
Class {
	#name : 'LPMemoryFunctionsTest',
	#superclass : 'TestCase',
	#instVars : [
		'machine',
		'memory',
		'expected'
	],
	#category : 'LinuxPharo-Machine-Tests',
	#package : 'LinuxPharo-Machine-Tests'
}

{ #category : 'helpers' }
LPMemoryFunctionsTest >> beyond [
	"-1 as a size_t"

	^ 16rFFFFFFFF
]

{ #category : 'helpers' }
LPMemoryFunctionsTest >> copy: aLength from: aSource to: aDestination in: aByteArray [
	"memmove of lib/string.c: upwards when the bytes move down, downwards when they move up"

	aDestination <= aSource
		ifTrue: [ 1 to: aLength do: [ :i | aByteArray at: aDestination + i put: (aByteArray at: aSource + i) ] ]
		ifFalse: [ aLength to: 1 by: -1 do: [ :i | aByteArray at: aDestination + i put: (aByteArray at: aSource + i) ] ]
]

{ #category : 'helpers' }
LPMemoryFunctionsTest >> fill [
	"No byte equal to its neighbours, nor to one at a distance the tests move by."

	1 to: memory size do: [ :i | memory at: i put: i * 7 \\ 251 ].
	expected := memory copy
]

{ #category : 'running' }
LPMemoryFunctionsTest >> setUp [

	super setUp.
	memory := ByteArray new: 1024.
	machine := L2PMachine basicNew.
	machine instVarNamed: 'memory' put: memory.
	self fill
]

{ #category : 'tests' }
LPMemoryFunctionsTest >> testMemcpy [

	#( 0 1 2 3 7 8 9 15 16 17 100 509 ) do: [ :length |
		self fill.
		self copy: length from: 3 to: 512 in: expected.
		self assert: (machine fn_memcpy: 512 _: 3 _: length) equals: 512.
		self assert: memory equals: expected ]
]

{ #category : 'tests' }
LPMemoryFunctionsTest >> testMemcpyUpToTheLastByte [

	self copy: 24 from: 0 to: 1000 in: expected.
	self assert: (machine fn_memcpy: 1000 _: 0 _: 24) equals: 1000.
	self assert: memory equals: expected
]

{ #category : 'tests' }
LPMemoryFunctionsTest >> testMemmoveInEveryOverlap [
	"Down and up, by one byte and by up to 20, and by nothing."

	-20 to: 20 do: [ :distance |
		#( 0 1 2 3 8 16 19 20 21 64 300 ) do: [ :length |
			self fill.
			self copy: length from: 100 to: 100 + distance in: expected.
			self assert: (machine fn_memmove: 100 + distance _: 100 _: length) equals: 100 + distance.
			self assert: memory equals: expected ] ]
]

{ #category : 'tests' }
LPMemoryFunctionsTest >> testMemsetInEveryLength [

	#( 0 16rA5 ) do: [ :byte |
		0 to: 70 do: [ :length |
			self fill.
			1 to: length do: [ :i | expected at: 50 + i put: byte ].
			self assert: (machine fn_memset: 50 _: byte _: length) equals: 50.
			self assert: memory equals: expected ] ]
]

{ #category : 'tests' }
LPMemoryFunctionsTest >> testMemsetTakesTheLowByte [
	"The value is an int: -1 arrives as 16rFFFFFFFF."

	#( 5 40 ) do: [ :length |
		#( 16rFFFFFFFF 255 16r100 0 16r12345678 16r78 ) pairsDo: [ :value :byte |
			machine fn_memset: 64 _: value _: length.
			1 to: length do: [ :i | self assert: (memory at: 64 + i) equals: byte ] ] ]
]

{ #category : 'tests' }
LPMemoryFunctionsTest >> testNothingIsTouchedForLengthZero [
	"C allows any address then."

	{ 0. 1024. 5000. self beyond } do: [ :address |
		self assert: (machine fn_memcpy: address _: 0 _: 0) equals: address.
		self assert: (machine fn_memcpy: 0 _: address _: 0) equals: 0.
		self assert: (machine fn_memmove: address _: 0 _: 0) equals: address.
		self assert: (machine fn_memmove: 0 _: address _: 0) equals: 0.
		self assert: (machine fn_memset: address _: 1 _: 0) equals: address ].
	self assert: memory equals: expected
]

{ #category : 'tests' }
LPMemoryFunctionsTest >> testOutsideOfTheMemoryIsAnErrorBeforeAnythingIsWritten [

	{ 25. 1025. self beyond } do: [ :length |
		self should: [ machine fn_memcpy: 1000 _: 0 _: length ] raise: Error.
		self should: [ machine fn_memcpy: 0 _: 1000 _: length ] raise: Error.
		self should: [ machine fn_memmove: 1000 _: 0 _: length ] raise: Error.
		self should: [ machine fn_memmove: 1000 _: 999 _: length ] raise: Error.
		self should: [ machine fn_memmove: 0 _: 1000 _: length ] raise: Error.
		#( 0 1 ) do: [ :byte | self should: [ machine fn_memset: 1000 _: byte _: length ] raise: Error ] ].
	#( 0 1 ) do: [ :byte | self should: [ machine fn_memset: 1024 _: byte _: 1 ] raise: Error ].
	self assert: memory equals: expected
]
