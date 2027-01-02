Extension { #name : 'LPKernelMachine' }

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_enter_user: aHandle _: aStackPointer [
	"void pharo_host_enter_user(long handle, unsigned long sp)

	Drop what the task was running and call the program's _start in its place. _start does
	not return; when it does, the kernel ends the process (pharo_user_returned). The program
	runs in the memory of its process, which the kernel made and switched to before."

	| thread |
	thread := self loader
		          threadOf: aHandle
		          kernel: self
		          memory: user
		          stackPointer: aStackPointer.
	current program: thread in: userMemory.
	^ self unwindTaskAndDo: [
		  thread start.
		  self fn_pharo_user_returned ]
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_load: anAddress _: aSize _: anInfoAddress [
	"long pharo_host_exec_load(const void *file, unsigned long size, struct pharo_exec *info)

	Answer a handle for the program in the file and fill in what memory its variables
	need (two 32-bit words: size, alignment), or ENOEXEC."

	| handle |
	handle := self loader load: (memory copyFrom: anAddress + 1 to: anAddress + aSize).
	handle ifNil: [ ^ 16r100000000 - 8 ].
	self writeRoomOf: handle at: anInfoAddress.
	^ handle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_known: aFileAddress _: anInfoAddress [
	"long pharo_host_exec_known(const struct pharo_exec_file *file, struct pharo_exec *info)

	What fn_pharo_host_exec_load:_:_: answers, for a file whose program I was told to
	remember; 0 for any other. The file itself is not read."

	| handle |
	handle := self loader loadAgain:
		          (self startedFiles at: (self fileNumbersAt: aFileAddress) ifAbsent: [ ^ 0 ]).
	self writeRoomOf: handle at: anInfoAddress.
	^ handle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_remember: aHandle _: aFileAddress [
	"void pharo_host_exec_remember(long handle, const struct pharo_exec_file *file)

	A file that was changed or removed is never asked for again, and nobody says so. When
	there are many, all are forgotten, and each is read once more when it is started."

	self startedFiles size >= 1000 ifTrue: [ startedFiles := nil ].
	self startedFiles at: (self fileNumbersAt: aFileAddress) put: (self loader programOf: aHandle).
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fileNumbersAt: anAddress [
	"The bytes of a struct pharo_exec_file, by which the kernel knows a file and its contents."

	^ memory copyFrom: anAddress + 1 to: anAddress + 32
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> startedFiles [
	"The classes of the programs that were started, by what the kernel knows their files by.
	Mine and not the loader's: the numbers mean something in one kernel only."

	^ startedFiles ifNil: [ startedFiles := Dictionary new ]
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> writeRoomOf: aHandle at: anInfoAddress [
	"Fill in a struct pharo_exec: what memory the variables of the program need."

	| room |
	room := self loader roomOf: aHandle.
	memory uint32AtOffset: anInfoAddress put: room first.
	memory uint32AtOffset: anInfoAddress + 4 put: room second
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_place: aHandle _: anAddress [
	"int pharo_host_exec_place(long handle, unsigned long data)

	The address is one of the program: it lies in the memory of the running process."

	self loader place: aHandle at: anAddress in: user.
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_probe: anAddress _: aLength [
	"int pharo_host_exec_probe(const void *head, unsigned int len)"

	^ (self loader canLoad: (memory copyFrom: anAddress + 1 to: anAddress + (aLength min: 4)))
		  ifTrue: [ 1 ]
		  ifFalse: [ 0 ]
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_fault_function: anAddress _: aSize [
	"void pharo_host_fault_function(char *buf, unsigned int size)

	The name of the C function the running program is in, which is where it failed when the
	kernel asks (pharo_user_fault)."

	| context name count |
	context := thisContext.
	[ (context receiver isKindOf: LPUserProgram) and: [ context receiver isMyFunction: context ] ] whileFalse: [
		context := context sender ].
	name := (context selector allButFirst: 3) asString copyUpTo: $:.
	count := name size min: aSize - 1.
	memory replaceFrom: anAddress + 1 to: anAddress + count with: name asByteArray startingAt: 1.
	memory at: anAddress + count + 1 put: 0.
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_task_clone: aFunctionNumber _: anArgument _: aStackTop [
	"unsigned long pharo_host_task_clone(long (*entry)(void *), void *arg, unsigned long stack_top)

	Called by the kernel inside a system call of a user program (clone, for vfork). The new
	task gets a copy of the program's calls, taken now, while they all wait for this system
	call. When the task first runs it calls the kernel's entry function, and then the copy
	goes on with what that answered as the result of its system call. The copy runs in the
	same instance of the program: the same memory and the same stack pointer."

	| task calls |
	calls := self userCallsOfRunningProgram.
	task := self newTask.
	task stackTop: aStackTop.
	self startTask: task doing: [
		| result |
		result := self perform: (functionTable at: aFunctionNumber) with: anArgument.
		self continue: calls with: result.
		self fn_pharo_user_returned ].
	^ task handle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_task_free: aHandle [
	"void pharo_host_task_free(unsigned long handle). The thread of a program that the task
	ran is over too; the memory of its process may go on with other threads."

	(tasks at: aHandle + 1) ifNotNil: [ :task | task program: nil in: nil ].
	^ super fn_pharo_host_task_free: aHandle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_task_thread: aFunctionNumber _: anArgument _: aStackTop _: aHandle _: aStackPointer [
	"unsigned long pharo_host_task_thread(long (*entry)(void *), void *arg, unsigned long stack_top, long user, unsigned long sp)

	Called by the kernel inside a system call of a user program (clone with a stack for the
	child). Nothing of the program's calls is copied: the new task runs another instance of
	the program, in the memory aHandle names, which is the caller's own for a thread. When
	the task first runs it calls the kernel's entry function, the way out of the system
	call, and then the program's function that the word at aStackPointer names."

	| task program thread |
	program := self systemCallOfRunningProgram receiver.
	task := self newTask.
	task stackTop: aStackTop.
	thread := program threadIn: (userMemories at: aHandle) bytes stackPointer: aStackPointer.
	task program: thread in: (userMemories at: aHandle).
	self startTask: task doing: [
		self perform: (functionTable at: aFunctionNumber) with: anArgument.
		thread startThread.
		self fn_pharo_user_returned ].
	^ task handle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_task_tls: aHandle _: aThreadPointer [
	"void pharo_host_task_tls(unsigned long handle, unsigned long tp): what the program of a
	new task gets from __pharo_get_tp (CLONE_SETTLS). Not for a task that shares the
	program's instance with its parent (vfork)."

	(tasks at: aHandle + 1) program threadPointer: aThreadPointer.
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> continue: aContext with: aValue [
	"Go on in aContext, the top of a copied chain of a program's calls that waits for the
	result of its system call, with aValue as that result. When the chain's last context
	returns, it returns to my sender in my place: I do not return myself."

	| bottom |
	bottom := aContext.
	[ bottom sender isNil ] whileFalse: [ bottom := bottom sender ].
	bottom privSender: thisContext sender.
	thisContext privSender: aContext.
	^ aValue
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> userCallsOfRunningProgram [
	"A copy of the calls the running task's program is in: from the method that passed the
	system call on to me, which is its top, down to the one that called _start. Every
	context in between belongs to the program or to a signal handler that runs on top of
	it. The copy's last context has no sender."

	| context program top |
	context := thisContext.
	[ context receiver isKindOf: LPUserProgram ] whileFalse: [ context := context sender ].
	top := context.
	program := context receiver.
	^ top copyTo: (program callsBelow: top) last sender
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> loader [
	"What turns executable files into classes of user programs."

	^ loader ifNil: [ loader := LPProgramLoader new ]
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> loader: aLoader [
	"Share a loader with other machines, so that a program that several of them run is read
	and translated once. Before the machine starts."

	loader := aLoader
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_task_fork: aFunctionNumber _: anArgument _: aStackTop _: aHandle [
	"unsigned long pharo_host_task_fork(long (*entry)(void *), void *arg, unsigned long stack_top, long user)

	Called by the kernel inside a system call of a user program (clone without CLONE_VM:
	fork). The kernel has copied the memory of the process already; aHandle names the copy.
	The new task gets the rest of a process of its own: a copy of the program's instance
	that runs in that memory, and a copy of the program's calls in which whatever belonged
	to the parent's instance or task belongs to the child's (LPChainCopier). When the task
	first runs it calls the kernel's entry function, and then the copy goes on with what
	that answered as the result of its system call."

	| task top program child copier calls |
	top := self systemCallOfRunningProgram.
	program := top receiver.
	task := self newTask.
	task stackTop: aStackTop.
	child := program copy.
	child memory: (userMemories at: aHandle) bytes.
	task program: child in: (userMemories at: aHandle).
	copier := LPChainCopier new.
	copier
		replace: program with: child;
		replace: current with: task.
	calls := copier copyFrom: top through: (program callsBelow: top) last.
	child mapJumpsWith: copier.
	self startTask: task doing: [
		| result |
		result := self perform: (functionTable at: aFunctionNumber) with: anArgument.
		self continue: calls with: result.
		self fn_pharo_user_returned ].
	^ task handle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> systemCallOfRunningProgram [
	"The context in which the running task's program passed its system call on to me: the
	top of the program's calls."

	| context |
	context := thisContext.
	[ context receiver isKindOf: LPUserProgram ] whileFalse: [ context := context sender ].
	^ context
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_clear: anAddress _: aLength [
	"unsigned long pharo_host_user_clear(unsigned long to, unsigned long n)"

	(anAddress < 4096 or: [ anAddress + aLength > user size ]) ifTrue: [ ^ aLength ].
	aLength == 0 ifFalse: [ user from: anAddress + 1 to: anAddress + aLength put: 0 ].
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_copy: aHandle [
	"long pharo_host_user_copy(long handle): a memory with the contents of another, for the
	child of a fork. ENOMEM when the limit does not allow it."

	| original |
	original := userMemories at: aHandle.
	(self userMemoryAllows: original size) ifFalse: [ ^ 16r100000000 - 12 ].
	^ self addUserMemory: original copy
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_create: aSize [
	"long pharo_host_user_create(unsigned long size): a memory of zeros for a process that
	starts a program. ENOMEM when the limit does not allow it."

	(self userMemoryAllows: aSize) ifFalse: [ ^ 16r100000000 - 12 ].
	^ self addUserMemory: (LPUserMemory new: aSize spares: self spareUserMemories)
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_free: aHandle [
	"void pharo_host_user_free(long handle). The kernel drops a memory when its last task
	has gone, which may be before it has switched to another."

	| dropped |
	dropped := userMemories removeKey: aHandle.
	dropped == userMemory ifTrue: [ self fn_pharo_host_user_switch: 0 ].
	dropped release.
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_map: aLength [
	"unsigned long pharo_host_user_map(unsigned long len): the address of len bytes of
	zeros, new in the memory of the running process. ENOMEM when there is no such memory
	or the limit does not allow it to grow."

	| address |
	userMemory ifNil: [ ^ 16r100000000 - 12 ].
	(userMemory canMap: aLength) ifFalse: [ ^ 16r100000000 - 12 ].
	(self userMemoryAllows: (userMemory growthFor: aLength)) ifFalse: [ ^ 16r100000000 - 12 ].
	address := userMemory map: aLength.
	user := userMemory bytes.
	^ address
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_read: aKernelAddress _: aUserAddress _: aLength [
	"unsigned long pharo_host_user_read(void *to, unsigned long from, unsigned long n)

	What copy_from_user and get_user become: bytes of the running process's memory to the
	kernel's. Answers the bytes not copied, which is none or all. The program's address is
	checked here; the kernel's is its own affair, as it is in every copy inside its memory.
	A word and a byte, which is what get_user mostly takes, are not block copies.

	The first page of a program's memory is never given out, so an address in it comes from
	a null pointer, here and in the other calls for user memory."

	(aUserAddress < 4096 or: [ aUserAddress + aLength > user size ]) ifTrue: [ ^ aLength ].
	aLength == 4 ifTrue: [
		memory uint32AtOffset: aKernelAddress put: (user uint32AtOffset: aUserAddress).
		^ 0 ].
	aLength == 1 ifTrue: [
		memory at: aKernelAddress + 1 put: (user at: aUserAddress + 1).
		^ 0 ].
	aLength == 0 ifFalse: [
		memory
			copyBytesFrom: aKernelAddress + 1
			to: aKernelAddress + aLength
			with: user
			startingAt: aUserAddress + 1 ].
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_string: aKernelAddress _: aUserAddress _: aCount [
	"long pharo_host_user_string(char *to, unsigned long from, long count)

	What strncpy_from_user becomes. The string with its zero byte is copied in one block.
	Answers its length without the zero; aCount when there is no zero within aCount bytes,
	which are copied then; EFAULT when the string leaves the program's memory first."

	| limit end length |
	aUserAddress < 4096 ifTrue: [ ^ 16r100000000 - 14 ].
	limit := aUserAddress + aCount min: user size.
	end := aUserAddress + 1.
	[ end <= limit and: [ (user at: end) ~~ 0 ] ] whileTrue: [ end := end + 1 ].
	length := end - 1 - aUserAddress.
	end > limit
		ifTrue: [
			length < aCount ifTrue: [ ^ 16r100000000 - 14 ].
			end := end - 1 ].
	end > aUserAddress ifTrue: [
		memory
			copyBytesFrom: aKernelAddress + 1
			to: aKernelAddress + (end - aUserAddress)
			with: user
			startingAt: aUserAddress + 1 ].
	^ length
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_strnlen: aUserAddress _: aCount [
	"long pharo_host_user_strnlen(unsigned long from, long count)

	What strnlen_user becomes: the length of a string with its zero byte; more than aCount
	when there is no zero within aCount bytes; 0 when the string leaves the program's
	memory first."

	| limit end |
	aUserAddress < 4096 ifTrue: [ ^ 0 ].
	limit := aUserAddress + aCount min: user size.
	end := aUserAddress + 1.
	[ end <= limit and: [ (user at: end) ~~ 0 ] ] whileTrue: [ end := end + 1 ].
	end <= limit ifTrue: [ ^ end - aUserAddress ].
	^ end - 1 - aUserAddress < aCount
		  ifTrue: [ 0 ]
		  ifFalse: [ aCount + 1 ]
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_switch: aHandle [
	"void pharo_host_user_switch(long handle): the running task uses this memory from now
	on; 0 is none, and then every access to user memory fails."

	userMemory := userMemories at: aHandle ifAbsent: [ nil ].
	user := userMemory
		        ifNil: [ #[  ] ]
		        ifNotNil: [ userMemory bytes ].
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_unmap: anAddress _: aLength [
	"int pharo_host_user_unmap(unsigned long address, unsigned long len): EINVAL when the
	range is not one that was mapped."

	(userMemory notNil and: [ userMemory unmap: anAddress length: aLength ]) ifFalse: [ ^ 16r100000000 - 22 ].
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_user_write: aUserAddress _: aKernelAddress _: aLength [
	"unsigned long pharo_host_user_write(unsigned long to, const void *from, unsigned long n)

	What copy_to_user and put_user become; see fn_pharo_host_user_read:_:_:."

	(aUserAddress < 4096 or: [ aUserAddress + aLength > user size ]) ifTrue: [ ^ aLength ].
	aLength == 4 ifTrue: [
		user uint32AtOffset: aUserAddress put: (memory uint32AtOffset: aKernelAddress).
		^ 0 ].
	aLength == 1 ifTrue: [
		user at: aUserAddress + 1 put: (memory at: aKernelAddress + 1).
		^ 0 ].
	aLength == 0 ifFalse: [
		user
			copyBytesFrom: aUserAddress + 1
			to: aUserAddress + aLength
			with: memory
			startingAt: aKernelAddress + 1 ].
	^ 0
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> addUserMemory: aUserMemory [
	"Answer a handle for it: the lowest number above 0 that names none."

	| handle |
	handle := 1.
	[ userMemories includesKey: handle ] whileTrue: [ handle := handle + 1 ].
	userMemories at: handle put: aUserMemory.
	^ handle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> spareUserMemories [
	"The ByteArrays of processes that have ended, which the next ones take (LPUserMemory)."

	^ spareUserMemories ifNil: [ spareUserMemories := OrderedCollection new ]
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> userLimit: aNumberOfBytesOrNil [
	"How many bytes the memories of all processes together may take; nil for no limit.
	The kernel does not count them: they are not part of its memory."

	userLimit := aNumberOfBytesOrNil
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> userMemories [
	"The memories of the processes, by the handles the kernel knows them by."

	^ userMemories
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> userMemoryAllows: aNumberOfBytes [
	"Whether the processes' memories may take this many bytes more."

	userLimit ifNil: [ ^ true ].
	aNumberOfBytes = 0 ifTrue: [ ^ true ].
	^ (userMemories inject: aNumberOfBytes into: [ :sum :each | sum + each size ]) <= userLimit
]
