"
I am the machine a translated Linux kernel runs on: the host of arch/pharo.

Tasks, interrupts, the clock, the timer, idling and stopping come from my superclass, LPMachine. I add what only this kernel asks for: its console, its command line, the size of its memory.

The kernel's functions are methods of a subclass of mine that llvm2pharo creates (L2PModuleCompiler>>machineSuperclass:). What arch/pharo asks of its host it declares as C functions without a body, in arch/pharo/include/asm/host.h; a call of one arrives here as a message, fn_<name> with one keyword part per argument. Addresses are offsets into the linear memory.

- commandLine: the kernel command line, a String.
- initrd: the initial RAM file system, a ByteArray holding a cpio archive; none unless set.
- loader: what loads the executables of user programs. The package LinuxPharo-User fills it and answers the kernel's questions about them; without that package the kernel has no user programs.
- userMemories, userMemory, user, userLimit, spareUserMemories: the memories of the processes by their handles, the one the running task uses, its ByteArray (an empty one while there is none), how many bytes all of them together may take (nil: no limit), and the ByteArrays of processes that ended, kept for the next ones. The package LinuxPharo-User fills them too (protocol user memory).
- startedFiles: the programs of the files that were started, so that a file is read once; the package LinuxPharo-User fills it.
- output: the stream the console writes to; the standard output unless set.
- networkDevice: an LPNetworkDevice, the kernel's eth0; none unless set.
- disks: the LPDisks, the kernel's pda, pdb and so on, in this order; none unless added. LPComputer keeps them over a restart.
- kvm: an LPKvm, what the host's /dev/kvm is passed on by; none unless set. The package LinuxPharo-Kvm answers the kernel's requests (protocol *LinuxPharo-Kvm).
- input: a stream that what is typed on the console comes from while the kernel runs; none unless set. type: puts bytes there directly.

	machine := (compiler machineSuperclass: LPKernelMachine; compile: module) new.
	machine commandLine: 'console=pharo'.
	machine initrd: ('initramfs.cpio' asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ]).
	machine boot

A call of a C function that nothing defines and I do not answer stops with the function's name. cStack answers the C functions that are running, innermost first.
"
Class {
	#name : 'LPKernelMachine',
	#superclass : 'LPMachine',
	#instVars : [
		'commandLine',
		'initrd',
		'loader',
		'output',
		'input',
		'inputProcess',
		'typed',
		'typedLock',
		'networkDevice',
		'userMemories',
		'userMemory',
		'user',
		'userLimit',
		'spareUserMemories',
		'startedFiles',
		'kvm',
		'disks'
	],
	#category : 'LinuxPharo-Kernel',
	#package : 'LinuxPharo-Kernel'
}

{ #category : 'inspecting' }
LPKernelMachine class >> missingParts [
	"What the kernel needs and nobody defines, in words. What it asks about /dev/kvm only
	when there is one is not missing: without LinuxPharo-Kvm there is none."

	^ (self missingSelectors collect: [ :each | self requiredSelectors at: each ]) reject: [ :each |
		  each includesSubstring: 'pharo_host_kvm_' ]
]

{ #category : 'accessing' }
LPKernelMachine >> addDisk: aDisk [
	"The kernel's next disk. Before the kernel starts: the driver asks once."

	disks addLast: aDisk
]

{ #category : 'running' }
LPKernelMachine >> boot [
	"Call start_kernel in the first task and wait until the machine stops. Answer the code the kernel halted with."

	^ self run: 'start_kernel'
]

{ #category : 'inspecting' }
LPKernelMachine >> cStackFrom: aContext [
	"The names of the C functions on the way to aContext, innermost first."

	| names context |
	names := OrderedCollection new.
	context := aContext.
	[ context isNil ] whileFalse: [
		(context receiver == self and: [ context selector beginsWith: 'fn_' ]) ifTrue: [
			names add: ((context selector copyFrom: 4 to: context selector size) copyUpTo: $:) ].
		context := context sender ].
	^ names
]

{ #category : 'accessing' }
LPKernelMachine >> commandLine [

	^ commandLine ifNil: [ '' ]
]

{ #category : 'accessing' }
LPKernelMachine >> commandLine: aString [

	commandLine := aString
]

{ #category : 'reflective operations' }
LPKernelMachine >> doesNotUnderstand: aMessage [
	"A C function that the kernel declares, nothing defines and I do not answer."

	(aMessage selector beginsWith: 'fn_') ifFalse: [ ^ super doesNotUnderstand: aMessage ].
	^ self error: 'The kernel called a function that is not defined: '
		  , ((aMessage selector copyFrom: 4 to: aMessage selector size) copyUpTo: $:)
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_command_line: anAddress _: aSize [
	"void pharo_host_command_line(char *buf, unsigned int size)"

	| bytes count |
	bytes := self commandLine asByteArray.
	count := bytes size min: aSize - 1.
	memory replaceFrom: anAddress + 1 to: anAddress + count with: bytes startingAt: 1.
	memory at: anAddress + count + 1 put: 0.
	^ 0
]

{ #category : 'console input' }
LPKernelMachine >> consoleInterrupt [
	"PHARO_IRQ_CONSOLE of arch/pharo/include/asm/host.h"

	^ 1
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_console_read: anAddress _: aSize [
	"unsigned int pharo_host_console_read(char *buf, unsigned int size)"

	| taken |
	taken := typedLock critical: [
		         | count bytes |
		         count := aSize min: typed size.
		         bytes := typed first: count.
		         typed := typed allButFirst: count.
		         bytes ].
	memory replaceFrom: anAddress + 1 to: anAddress + taken size with: taken startingAt: 1.
	^ taken size
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_console_write: anAddress _: aLength [
	"void pharo_host_console_write(const char *s, unsigned int len)"

	self output
		nextPutAll: (memory copyFrom: anAddress + 1 to: anAddress + aLength) asString;
		flush.
	^ 0
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_describe: aNumber _: anAddress _: aSize [
	"void pharo_host_describe(unsigned int what, char *buf, unsigned int size)"

	| text bytes count |
	text := (Smalltalk vm getSystemAttribute: (aNumber = 0
			   ifTrue: [ 1006 ]
			   ifFalse: [ 1003 ])) asString.
	"1006: the version of the VM, and then what compiled it."
	bytes := (text copyReplaceAll: ' Compiler' with: String lf) lines first asByteArray.
	count := bytes size min: aSize - 1.
	memory replaceFrom: anAddress + 1 to: anAddress + count with: bytes startingAt: 1.
	memory at: anAddress + count + 1 put: 0.
	^ 0
]

{ #category : 'host - disks' }
LPKernelMachine >> diskRequest: aBlock [
	"Answer 0 when aBlock could do it, and -EIO when it could not. The kernel says which
	disk and which sector; the image knows why."

	^ [
	  aBlock value.
	  0 ]
		  on: Error
		  do: [ :error |
			  self output nextPutAll: '[pharo] disk: ' , error description; lf; flush.
			  16rFFFFFFFB ]
]

{ #category : 'host - disks' }
LPKernelMachine >> fn_pharo_host_disk_config: aNumber _: anAddress _: aSize [
	"unsigned int pharo_host_disk_config(unsigned int dev, struct pharo_disk_config *config, unsigned int size)

	struct pharo_disk_config: sectors, 64 bits; flags, 32 bits, of which bit 0 says read
	only; 4 bytes that are not used."

	| disk bytes count |
	disk := disks at: aNumber + 1 ifAbsent: [ ^ 0 ].
	bytes := ByteArray new: 16.
	bytes uint64AtOffset: 0 put: disk sectors.
	bytes uint32AtOffset: 8 put: (disk isReadOnly
			 ifTrue: [ 1 ]
			 ifFalse: [ 0 ]).
	count := aSize min: bytes size.
	memory replaceFrom: anAddress + 1 to: anAddress + count with: bytes startingAt: 1.
	^ count
]

{ #category : 'host - disks' }
LPKernelMachine >> fn_pharo_host_disk_flush: aNumber [
	"int pharo_host_disk_flush(unsigned int dev)"

	^ self diskRequest: [ (disks at: aNumber + 1) flush ]
]

{ #category : 'host - disks' }
LPKernelMachine >> fn_pharo_host_disk_read: aNumber _: aSector _: anAddress _: aLength [
	"int pharo_host_disk_read(unsigned int dev, unsigned long long sector, void *buf, unsigned int len)"

	^ self diskRequest: [
		  (disks at: aNumber + 1)
			  read: aLength
			  from: aSector
			  into: memory
			  startingAt: anAddress + 1 ]
]

{ #category : 'host - disks' }
LPKernelMachine >> fn_pharo_host_disk_write: aNumber _: aSector _: anAddress _: aLength [
	"int pharo_host_disk_write(unsigned int dev, unsigned long long sector, const void *buf, unsigned int len)"

	^ self diskRequest: [
		  (disks at: aNumber + 1)
			  write: aLength
			  to: aSector
			  from: memory
			  startingAt: anAddress + 1 ]
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_initrd_read: anAddress [
	"void pharo_host_initrd_read(void *to)"

	memory replaceFrom: anAddress + 1 to: anAddress + self initrd size with: self initrd startingAt: 1.
	^ 0
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_initrd_size [
	"unsigned long pharo_host_initrd_size(void)"

	^ self initrd size
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_kvm_present [
	"int pharo_host_kvm_present(void)"

	^ kvm
		  ifNil: [ 0 ]
		  ifNotNil: [ 1 ]
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_memory_size [
	"unsigned long pharo_host_memory_size(void)"

	^ memory size
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_net_config: aNumber _: anAddress _: aSize [
	"unsigned int pharo_host_net_config(unsigned int dev, struct pharo_net_config *config, unsigned int size)

	struct pharo_net_config: mtu and max_mtu, two 32-bit words; mac, 6 bytes; 2 bytes that
	are not used."

	| bytes count |
	(aNumber = 0 and: [ networkDevice notNil ]) ifFalse: [ ^ 0 ].
	bytes := ByteArray new: 16.
	bytes uint32AtOffset: 0 put: networkDevice mtu.
	bytes uint32AtOffset: 4 put: networkDevice maximumMtu.
	bytes replaceFrom: 9 to: 14 with: networkDevice hardwareAddress startingAt: 1.
	count := aSize min: bytes size.
	memory replaceFrom: anAddress + 1 to: anAddress + count with: bytes startingAt: 1.
	^ count
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_net_read: aNumber _: anAddress _: aSize [
	"unsigned int pharo_host_net_read(unsigned int dev, void *buf, unsigned int size)"

	| frame |
	[
	frame := networkDevice take.
	frame ifNil: [ ^ 0 ].
	frame size > aSize ] whileTrue.
	memory replaceFrom: anAddress + 1 to: anAddress + frame size with: frame startingAt: 1.
	^ frame size
]

{ #category : 'host' }
LPKernelMachine >> fn_pharo_host_net_write: aNumber _: anAddress _: aLength [
	"void pharo_host_net_write(unsigned int dev, const void *frame, unsigned int len)"

	networkDevice transmit: (memory copyFrom: anAddress + 1 to: anAddress + aLength).
	^ 0
]

{ #category : 'events' }
LPKernelMachine >> imageOpened [

	super imageOpened.
	kvm ifNotNil: [ kvm imageOpened ]
]

{ #category : 'initialization' }
LPKernelMachine >> initialize [

	super initialize.
	disks := OrderedCollection new.
	typed := ByteArray new.
	typedLock := Semaphore forMutualExclusion.
	userMemories := Dictionary new.
	user := ByteArray new
]

{ #category : 'accessing' }
LPKernelMachine >> initrd [

	^ initrd ifNil: [ #[  ] ]
]

{ #category : 'accessing' }
LPKernelMachine >> initrd: aByteArray [

	initrd := aByteArray
]

{ #category : 'accessing' }
LPKernelMachine >> input: aStream [
	"What is typed while the kernel runs comes from aStream. It waits in waitForData until
	there is something, and next: answers what is there without waiting, nothing at the end:
	what Stdio stdin does when it is a terminal."

	input := aStream
]

{ #category : 'console input' }
LPKernelMachine >> inputLoop [
	"The console's device: a process above the tasks. It ends when the stream does."

	| bytes |
	[
	input waitForData.
	bytes := input next: 256.
	bytes isEmpty ] whileFalse: [ self type: bytes ]
]

{ #category : 'accessing' }
LPKernelMachine >> networkDevice [

	^ networkDevice
]

{ #category : 'accessing' }
LPKernelMachine >> networkDevice: aDevice [
	"The kernel's eth0. Set it before the kernel starts: the driver asks once."

	networkDevice := aDevice.
	aDevice machine: self
]

{ #category : 'interrupts' }
LPKernelMachine >> networkInterrupt [
	"PHARO_IRQ_NET of arch/pharo/include/asm/host.h"

	^ 2
]

{ #category : 'accessing' }
LPKernelMachine >> output [

	^ output ifNil: [ output := Stdio stdout ]
]

{ #category : 'accessing' }
LPKernelMachine >> output: aStream [

	output := aStream
]

{ #category : 'running' }
LPKernelMachine >> startProcesses [

	super startProcesses.
	input ifNil: [ ^ self ].
	inputProcess := [
	                [ self inputLoop ]
		                on: Error
		                do: [ :error | self failedWith: error inTask: (current ifNotNil: [ :task | task handle ]) ] ] newProcess.
	inputProcess
		priority: clockPriority;
		name: 'linux console input';
		resume
]

{ #category : 'running' }
LPKernelMachine >> stopProcesses [

	(inputProcess notNil and: [ inputProcess ~~ Processor activeProcess ]) ifTrue: [ inputProcess terminate ].
	inputProcess := nil.
	kvm ifNotNil: [ kvm shutDown ].
	super stopProcesses
]

{ #category : 'console input' }
LPKernelMachine >> type: someBytes [
	"As if someBytes were typed on the console. The kernel hears of it through the console's
	interrupt and takes it when its terminal is open; until then it waits here. Sent before
	the kernel starts, or by a device, which is a process above the tasks."

	someBytes isEmpty ifTrue: [ ^ self ].
	typedLock critical: [ typed := typed , someBytes asByteArray ].
	self raiseInterrupt: self consoleInterrupt
]
