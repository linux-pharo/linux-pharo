"
I check the memory of a process (LPUserMemory): what it hands out when a program maps memory, what it takes back, that a copy for a child of fork is apart from the original, and that the programs that run in it are told when it grows. I also check the chain copier on a chain of my own: the copy of a call that is in progress returns on its own.
"
Class {
	#name : 'LPUserMemoryTest',
	#superclass : 'TestCase',
	#category : 'LinuxPharo-User-Tests',
	#package : 'LinuxPharo-User-Tests'
}

{ #category : 'tests' }
LPUserMemoryTest >> testACopyIsApart [
	"fork: the child has the parent's contents and free ranges, and neither sees what the
	other does afterwards."

	| parent child first second |
	parent := LPUserMemory new: 8192.
	first := parent map: 8192.
	second := parent map: 4096.
	parent unmap: first length: 4096.
	parent bytes at: second + 1 put: 7.
	child := parent copy.
	self assert: (child bytes at: second + 1) equals: 7.
	child bytes at: second + 1 put: 9.
	self assert: (parent bytes at: second + 1) equals: 7.
	self assert: (child map: 4096) equals: first.
	self assert: (parent map: 4096) equals: first.
	self assert: (child map: 4096) equals: child top - 4096.
	self assert: parent top equals: 8192 + 12288
]

{ #category : 'tests' }
LPUserMemoryTest >> testAnEndedMemoryIsTheNextOnesAndHoldsZeros [
	"The ByteArray of a process that ended serves the next one that fits it: a process that
	starts finds zeros in it, and a child of fork its parent's contents and zeros above."

	| spares first bytes second parent child |
	spares := OrderedCollection new.
	parent := LPUserMemory new: 8192 spares: spares.
	parent bytes at: 1 put: 7.
	first := LPUserMemory new: 8192 spares: spares.
	bytes := first bytes.
	bytes from: 1 to: 8192 put: 255.
	first release.
	self assert: spares size equals: 1.
	second := LPUserMemory new: 8192 spares: spares.
	self assert: second bytes identicalTo: bytes.
	self assert: spares isEmpty.
	self assert: (second bytes allSatisfy: [ :each | each = 0 ]).
	second bytes from: 1 to: 8192 put: 255.
	second release.
	child := parent copy.
	self assert: child bytes identicalTo: bytes.
	self assert: (child bytes at: 1) equals: 7.
	self assert: ((child bytes copyFrom: 2 to: 8192) allSatisfy: [ :each | each = 0 ]).
	self deny: child bytes identicalTo: parent bytes
]

{ #category : 'tests' }
LPUserMemoryTest >> testGrowingKeepsTheContentsAndTellsThePrograms [

	| memory program address before |
	memory := LPUserMemory new: 4096.
	program := LPUserProgram basicNew.
	program memory: memory bytes.
	memory add: program.
	memory bytes at: 100 put: 42.
	before := memory bytes.
	address := memory map: 1024 * 1024.
	self assert: address equals: 4096.
	self deny: memory bytes identicalTo: before.
	self assert: program memory identicalTo: memory bytes.
	self assert: (memory bytes at: 100) equals: 42.
	self assert: memory size >= (4096 + (1024 * 1024)).
	"What is mapped next fits into the room that growing left, or the memory grows by half."
	memory map: 4096.
	before := memory bytes.
	self assert: (memory growthFor: 4096) equals: 0.
	memory map: memory size - memory top.
	self assert: memory bytes identicalTo: before.
	self assert: (memory growthFor: 4096) >= (memory size // 2)
]

{ #category : 'tests' }
LPUserMemoryTest >> testMappedMemoryIsZerosAgainAfterItWasUnmapped [

	| memory first second |
	memory := LPUserMemory new: 4096.
	first := memory map: 8192.
	second := memory map: 4096.
	memory bytes from: first + 1 to: first + 8192 put: 255.
	self assert: (memory unmap: first length: 8192).
	self assert: (memory map: 4096) equals: first.
	self assert: (memory bytes at: first + 1) equals: 0.
	self assert: (memory map: 4096) equals: first + 4096.
	self assert: (memory bytes at: first + 8192) equals: 0.
	self assert: (memory map: 4096) equals: second + 4096
]

{ #category : 'tests' }
LPUserMemoryTest >> testTheKernelIsRefusedMemoryBeyondTheLimit [
	"The kernel does not count the memories of its processes; the machine can be given a
	limit for all of them together. Beyond it a process that starts, a fork and a mapping
	that would make a memory grow get ENOMEM, and what an ended process gives back is
	there for the next."

	| machine noMemory first second |
	machine := self machineWithoutAKernel.
	noMemory := 16r100000000 - 12.
	machine userLimit: 16384.
	first := machine fn_pharo_host_user_create: 8192.
	self assert: first equals: 1.
	second := machine fn_pharo_host_user_copy: first.
	self assert: second equals: 2.
	self assert: (machine fn_pharo_host_user_copy: first) equals: noMemory.
	self assert: (machine fn_pharo_host_user_create: 4096) equals: noMemory.
	machine fn_pharo_host_user_switch: second.
	self assert: (machine fn_pharo_host_user_map: 4096) equals: noMemory.
	machine fn_pharo_host_user_free: second.
	self assert: (machine fn_pharo_host_user_map: 4096) equals: noMemory.
	self assert: (machine fn_pharo_host_user_copy: first) equals: 2.
	machine userLimit: nil.
	self assert: (machine fn_pharo_host_user_copy: first) equals: 3
]

{ #category : 'tests' }
LPUserMemoryTest >> testTheKernelReachesOnlyTheMemoryOfTheRunningProcess [
	"The calls for user memory: bytes go to and from the memory that was switched to, an
	address outside of it is answered with the bytes that were not moved, and with no
	memory every access fails. So does one in the first page, where a null pointer leads."

	| machine kernel first second |
	machine := self machineWithoutAKernel.
	kernel := ByteArray new: 4096.
	machine instVarNamed: 'memory' put: kernel.
	first := machine fn_pharo_host_user_create: 8192.
	second := machine fn_pharo_host_user_create: 8192.
	kernel replaceFrom: 1 to: 6 with: 'first' asByteArray , #[ 0 ] startingAt: 1.
	self assert: (machine fn_pharo_host_user_write: 5000 _: 0 _: 6) equals: 6.
	machine fn_pharo_host_user_switch: first.
	self assert: (machine fn_pharo_host_user_write: 5000 _: 0 _: 6) equals: 0.
	self assert: (machine fn_pharo_host_user_write: 8190 _: 0 _: 6) equals: 6.
	machine fn_pharo_host_user_switch: second.
	self assert: (machine fn_pharo_host_user_read: 200 _: 5000 _: 4) equals: 0.
	self assert: (kernel uint32AtOffset: 200) equals: 0.
	self assert: (machine fn_pharo_host_user_strnlen: 5000 _: 64) equals: 1.
	machine fn_pharo_host_user_switch: first.
	self assert: (machine fn_pharo_host_user_strnlen: 5000 _: 64) equals: 6.
	self assert: (machine fn_pharo_host_user_strnlen: 5000 _: 3) equals: 4.
	"A string that runs to the end of the memory without a zero."
	kernel from: 1001 to: 1192 put: 120.
	self assert: (machine fn_pharo_host_user_write: 8000 _: 1000 _: 192) equals: 0.
	self assert: (machine fn_pharo_host_user_strnlen: 8000 _: 4096) equals: 0.
	self assert: (machine fn_pharo_host_user_strnlen: 8000 _: 100) equals: 101.
	self assert: (machine fn_pharo_host_user_string: 300 _: 5000 _: 64) equals: 5.
	self assert: (kernel copyFrom: 301 to: 306) equals: 'first' asByteArray , #[ 0 ].
	self assert: (machine fn_pharo_host_user_string: 400 _: 5000 _: 3) equals: 3.
	self assert: (kernel copyFrom: 401 to: 404) equals: 'fir' asByteArray , #[ 0 ].
	self assert: (machine fn_pharo_host_user_string: 400 _: 8000 _: 4096) equals: 16r100000000 - 14.
	self assert: (machine fn_pharo_host_user_clear: 5000 _: 6) equals: 0.
	self assert: (machine fn_pharo_host_user_strnlen: 5000 _: 64) equals: 1.
	self assert: (machine fn_pharo_host_user_clear: 8190 _: 6) equals: 6.
	self assert: (machine fn_pharo_host_user_write: 0 _: 0 _: 6) equals: 6.
	self assert: (machine fn_pharo_host_user_read: 200 _: 4092 _: 4) equals: 4.
	self assert: (machine fn_pharo_host_user_clear: 8 _: 4) equals: 4.
	self assert: (machine fn_pharo_host_user_strnlen: 0 _: 64) equals: 0.
	self assert: (machine fn_pharo_host_user_string: 300 _: 0 _: 64) equals: 16r100000000 - 14.
	self assert: (machine fn_pharo_host_user_read: 200 _: 0 _: 0) equals: 0.
	machine fn_pharo_host_user_free: first.
	self assert: (machine fn_pharo_host_user_read: 200 _: 5000 _: 4) equals: 4
]

{ #category : 'tests' }
LPUserMemoryTest >> testUnmappingJoinsRangesAndLowersTheTop [

	| memory a b c |
	memory := LPUserMemory new: 4096.
	a := memory map: 4096.
	b := memory map: 4096.
	c := memory map: 4096.
	self assert: (memory unmap: a length: 4096).
	self assert: (memory unmap: c length: 4096).
	self assert: memory top equals: c.
	"The middle one joins the first, and the two together reach the top."
	self assert: (memory unmap: b length: 4096).
	self assert: memory top equals: a.
	self assert: (memory map: 12288) equals: a
]

{ #category : 'tests' }
LPUserMemoryTest >> testUnmappingWhatIsNotMappedIsRefused [

	| memory address |
	memory := LPUserMemory new: 4096.
	address := memory map: 8192.
	memory map: 4096.
	self deny: (memory unmap: memory top length: 4096).
	self deny: (memory unmap: address length: 0).
	self assert: (memory unmap: address length: 4096).
	self deny: (memory unmap: address length: 4096).
	self deny: (memory unmap: address length: 8192).
	self assert: (memory unmap: address + 4096 length: 4096)
]

{ #category : 'tests' }
LPUserMemoryTest >> testTheCopyOfACallReturnsOnItsOwn [
	"What fork does with the calls of a program, on two methods of mine: the copy of a call
	that waits for a value goes on with the value it is given, on the copy's receiver, with
	its own Array for the values a block writes to."

	| original other copier top bottom answers |
	original := self class new.
	other := self class new.
	answers := OrderedCollection new.
	answers add: (original outerCallCopying: [ :context |
			 | outer |
			 outer := context.
			 [ outer method == (self class >> #outerCallCopying:) ] whileFalse: [ outer := outer sender ].
			 copier := LPChainCopier new.
			 copier replace: original with: other.
			 top := copier copyFrom: context through: outer.
			 bottom := copier mapped: outer.
			 1 ]).
	answers add: (self resume: top bottom: bottom with: 2).
	self assert: answers asArray equals: { { original. 11 }. { other. 12 } }
]

{ #category : 'helpers' }
LPUserMemoryTest >> machineWithoutAKernel [
	"A kernel machine that is asked only for user memory: no kernel is translated for it,
	so it has no memory of its own unless a test gives it one."

	^ LPKernelMachine basicNew
		  instVarNamed: 'userMemories' put: Dictionary new;
		  instVarNamed: 'user' put: ByteArray new;
		  yourself
]

{ #category : 'helpers' }
LPUserMemoryTest >> innerCall: aBlock [
	"The call that is copied while it waits for aBlock's value."

	^ aBlock value: thisContext
]

{ #category : 'helpers' }
LPUserMemoryTest >> outerCallCopying: aBlock [
	"A method with a temporary that a block writes to, which the compiler keeps in an
	Array beside the context."

	| sum |
	sum := 10.
	#( 0 ) do: [ :each | sum := sum + each + (self innerCall: aBlock) ].
	^ {
		  self.
		  sum }
]

{ #category : 'helpers' }
LPUserMemoryTest >> resume: top bottom: bottom with: aValue [
	"Run a copied chain here: its top goes on with aValue as the value it waited for, and
	what its bottom returns is what this answers."

	bottom privSender: thisContext sender.
	thisContext privSender: top.
	^ aValue
]
