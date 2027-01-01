"
I am the part of a kernel machine that would reach the memory of a user program if every process had a ByteArray to itself: the calls that the kernel's accessors for user memory (copy_from_user, copy_to_user, get_user, put_user, clear_user, strncpy_from_user) would become. uaccess.st times me against what the kernel does today, where its memory and the program's are one ByteArray.

- memory: the kernel's linear memory.
- user: the memory of the process that runs.

Each call answers what the C function answers: the bytes it could not copy, or the length of the string, or EFAULT. An address of the program is checked against the size of its memory before anything is touched; an address of the kernel is trusted as it is today.
"
Class {
	#name : 'LPUserDoor',
	#superclass : 'Object',
	#instVars : [
		'memory',
		'user'
	],
	#category : 'LinuxPharo-ForkExperiment',
	#package : 'LinuxPharo-ForkExperiment'
}

{ #category : 'instance creation' }
LPUserDoor class >> kernel: aByteArray user: anotherByteArray [

	^ self new setKernel: aByteArray user: anotherByteArray
]

{ #category : 'user memory' }
LPUserDoor >> fn_pharo_host_clear_user: anAddress _: aLength [
	"unsigned long pharo_host_clear_user(void __user *to, unsigned long n)"

	anAddress + aLength > user size ifTrue: [ ^ aLength ].
	aLength == 0 ifFalse: [ user from: anAddress + 1 to: anAddress + aLength put: 0 ].
	^ 0
]

{ #category : 'user memory' }
LPUserDoor >> fn_pharo_host_copy_from_user: aKernelAddress _: aUserAddress _: aLength [
	"unsigned long pharo_host_copy_from_user(void *to, const void __user *from, unsigned long n)

	A word is what get_user takes, so it is not a block copy."

	aUserAddress + aLength > user size ifTrue: [ ^ aLength ].
	aLength == 4 ifTrue: [
		memory uint32AtOffset: aKernelAddress put: (user uint32AtOffset: aUserAddress).
		^ 0 ].
	aLength == 0 ifFalse: [
		memory
			copyBytesFrom: aKernelAddress + 1
			to: aKernelAddress + aLength
			with: user
			startingAt: aUserAddress + 1 ].
	^ 0
]

{ #category : 'user memory' }
LPUserDoor >> fn_pharo_host_copy_to_user: aUserAddress _: aKernelAddress _: aLength [
	"unsigned long pharo_host_copy_to_user(void __user *to, const void *from, unsigned long n)"

	aUserAddress + aLength > user size ifTrue: [ ^ aLength ].
	aLength == 4 ifTrue: [
		user uint32AtOffset: aUserAddress put: (memory uint32AtOffset: aKernelAddress).
		^ 0 ].
	aLength == 0 ifFalse: [
		user
			copyBytesFrom: aUserAddress + 1
			to: aUserAddress + aLength
			with: memory
			startingAt: aKernelAddress + 1 ].
	^ 0
]

{ #category : 'user memory' }
LPUserDoor >> fn_pharo_host_strncpy_from_user: aKernelAddress _: aUserAddress _: aMaximum [
	"long pharo_host_strncpy_from_user(char *to, const char __user *from, long max)

	Find the zero byte in the program's memory, then copy the string with it in one
	block. Answers the length without the zero; the maximum when there is no zero within
	it; EFAULT when the string runs out of the program's memory."

	| limit end length |
	limit := aUserAddress + aMaximum min: user size.
	end := aUserAddress + 1.
	[ end <= limit and: [ (user at: end) ~~ 0 ] ] whileTrue: [ end := end + 1 ].
	length := end - 1 - aUserAddress.
	end > limit ifTrue: [
		length < aMaximum ifTrue: [ ^ 16r100000000 - 14 ].
		length == 0 ifFalse: [
			memory
				copyBytesFrom: aKernelAddress + 1
				to: aKernelAddress + length
				with: user
				startingAt: aUserAddress + 1 ].
		^ length ].
	memory
		copyBytesFrom: aKernelAddress + 1
		to: aKernelAddress + length + 1
		with: user
		startingAt: aUserAddress + 1.
	^ length
]

{ #category : 'initialization' }
LPUserDoor >> setKernel: aByteArray user: anotherByteArray [

	memory := aByteArray.
	user := anotherByteArray
]
