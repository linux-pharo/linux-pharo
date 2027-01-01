Extension { #name : 'L2PMachine' }

{ #category : '*LinuxPharo-Machine' }
L2PMachine >> fn_memcpy: aDestination _: aSource _: aLength [
	"void *memcpy(void *dest, const void *src, size_t n)

	The C functions that move memory, for a program that declares them without defining
	them: the kernel and the C library of arch/pharo. A program that does define one runs
	its own. Lengths are unsigned, and a length of 0 touches nothing, wherever the
	addresses point."

	aLength == 0 ifFalse: [
		memory
			copyBytesFrom: aDestination + 1
			to: aDestination + aLength
			with: memory
			startingAt: aSource + 1 ].
	^ aDestination
]

{ #category : '*LinuxPharo-Machine' }
L2PMachine >> fn_memmove: aDestination _: aSource _: aLength [
	"void *memmove(void *dest, const void *src, size_t n)

	The primitive copies upwards. That is right for overlapping ranges only when they move
	down; bytes that move up onto themselves are taken out of the memory first."

	aLength == 0 ifTrue: [ ^ aDestination ].
	(aDestination <= aSource or: [ aSource + aLength <= aDestination ]) ifTrue: [
		memory
			copyBytesFrom: aDestination + 1
			to: aDestination + aLength
			with: memory
			startingAt: aSource + 1.
		^ aDestination ].
	"The copy taken out is as large as the length says: look at the length before."
	aDestination + aLength > memory size ifTrue: [ ^ self error: 'memmove reaches beyond the end of the memory' ].
	memory
		copyBytesFrom: aDestination + 1
		to: aDestination + aLength
		with: (memory copyFrom: aSource + 1 to: aSource + aLength)
		startingAt: 1.
	^ aDestination
]

{ #category : '*LinuxPharo-Machine' }
L2PMachine >> fn_memset: aDestination _: aValue _: aLength [
	"void *memset(void *s, int c, size_t n)

	from:to:put: writes one byte and doubles what is written by copying it, which takes
	several copies for a short range. Most fills are short and with zeros: those are one
	copy of zeros. Up to a dozen other bytes are written one by one."

	| byte |
	aLength == 0 ifTrue: [ ^ aDestination ].
	byte := aValue bitAnd: 255.
	(byte == 0 and: [ aLength <= 64 ]) ifTrue: [
		memory
			copyBytesFrom: aDestination + 1
			to: aDestination + aLength
			with: #[ 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 ]
			startingAt: 1.
		^ aDestination ].
	aDestination + aLength > memory size ifTrue: [ ^ self error: 'memset reaches beyond the end of the memory' ].
	aLength > 12
		ifTrue: [ memory from: aDestination + 1 to: aDestination + aLength put: byte ]
		ifFalse: [ aDestination + 1 to: aDestination + aLength do: [ :index | memory at: index put: byte ] ].
	^ aDestination
]
