Extension { #name : 'ByteArray' }

{ #category : '*LinuxPharo-Machine' }
ByteArray >> copyBytesFrom: start to: stop with: aByteArray startingAt: sourceStart [
	"replaceFrom:to:with:startingAt: that copies all or nothing. The primitive checks both
	ranges before it writes; that method then goes on byte by byte up to the one that is
	outside, which for a C program with a wrong length is the rest of its memory.
	The primitive also fails when aByteArray is something that stands in front of one
	(LPWatchedMemory, for debugging): then the copy is made from what it answers as bytes."

	<primitive: 105>
	aByteArray class == ByteArray ifFalse: [
		^ self copyBytesFrom: start to: stop with: aByteArray bytes startingAt: sourceStart ].
	^ self error: 'bytes ' , start printString , ' to ' , stop printString , ' of ' , self size printString
		  , ' cannot be copied from ' , sourceStart printString , ' on, in ' , aByteArray size printString
]
