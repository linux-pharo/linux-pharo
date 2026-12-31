Extension { #name : 'LPKernelMachine' }

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_enter_user: aHandle _: aStackPointer [
	"void pharo_host_enter_user(long handle, unsigned long sp)

	Drop what the task was running and call the program's _start in its place. _start does
	not return; when it does, the kernel ends the process (pharo_user_returned)."

	| programClass |
	programClass := self loader enter: aHandle.
	^ self unwindTaskAndDo: [
		  (programClass on: self memory: memory stackPointer: aStackPointer) start.
		  self fn_pharo_user_returned ]
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_load: anAddress _: aSize _: anInfoAddress [
	"long pharo_host_exec_load(const void *file, unsigned long size, struct pharo_exec *info)

	Answer a handle for the program in the file and fill in what memory its variables
	need (two 32-bit words: size, alignment), or ENOEXEC."

	| handle room |
	handle := self loader load: (memory copyFrom: anAddress + 1 to: anAddress + aSize).
	handle ifNil: [ ^ 16r100000000 - 8 ].
	room := self loader roomOf: handle.
	memory uint32AtOffset: anInfoAddress put: room first.
	memory uint32AtOffset: anInfoAddress + 4 put: room second.
	^ handle
]

{ #category : '*LinuxPharo-User' }
LPKernelMachine >> fn_pharo_host_exec_place: aHandle _: anAddress [
	"int pharo_host_exec_place(long handle, unsigned long data)"

	self loader place: aHandle at: anAddress in: memory.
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
LPKernelMachine >> loader [
	"What turns executable files into classes of user programs."

	^ loader ifNil: [ loader := LPProgramLoader new ]
]
