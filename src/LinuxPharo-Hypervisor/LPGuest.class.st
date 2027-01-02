"
I am one small Linux of a hypervisor: a name, the file system it boots with, the command it runs, its console and what became of it. What a container is to Docker, I am to my hypervisor.

	guest := hypervisor create: 'web'.
	guest initrd: bytes; command: #( 'httpd' '-f' ).
	guest start.

State. state is #created until I am started, #running while my machine runs, and #exited when it has ended. createdAt, startedAt and finishedAt are DateAndTimes. After the end, exitCode is

- what the command exited with, or 128 plus the number of the signal that ended it,
- what the kernel halted with (0 for poweroff, 1 for reboot),
- 137 when the power was cut (kill, and stop after its time),
- 255 when the machine stopped with an error, which failure then answers.

An exited guest can be started again. It gets a new machine, and its console goes on.

What to run. initrd is a cpio archive, not compressed. Without a command the kernel starts its /init. With one, I put a second archive behind yours with the agent of my hypervisor in it, which becomes the first program (rdinit=), runs the command and ends the machine with the command's exit status. process is then the command as an LPGuestProcess: before start, set there whether it has a terminal, takes input, and where it runs. environment: gives variables to every program of the guest, hostname: a name to the machine, and nameServer: a name server.

Files of the host. addVolume: gives the command a directory or a file of the host (LPGuestVolume). Volumes are mounted before the command starts; when one cannot be, the guest ends. startFailure says why, as it does when the command could not be started; waitStarted waits for that answer.

More. kvm: gives the programs a /dev/kvm, and memoryLimit: is how many bytes the memories of all programs may take together.

More programs. While I run a command, newProcess: answers an LPGuestProcess for another one, which shares the files and the processes of the machine.

What it wrote. console holds every byte, also what the kernel wrote. output is what the command wrote, of each boot, and what the kernel wrote in one in which the command did not start.

Asking to stop. stop asks and waits; when the machine has not ended in that time it cuts the power. The command gets SIGTERM, which, as the first program of a machine or of a container, it does not notice when it has no handler for it. signal: asks for another signal. Without a command stop types the line 'exit' on the console, which ends a shell that is the first program; stopRequest: sets another line.

Network. network: takes anything that answers connect:named: with a port, and disconnect:, such as a VSSwitch of mininet-pharo. I am then 10.0.x.y, from my number, on a device of my own; address: sets another address and gateway: a default route. Set these before start.
"
Class {
	#name : 'LPGuest',
	#superclass : 'Object',
	#instVars : [
		'hypervisor',
		'name',
		'number',
		'initrd',
		'command',
		'kernelOptions',
		'network',
		'address',
		'gateway',
		'stopRequest',
		'console',
		'state',
		'exitCode',
		'failure',
		'createdAt',
		'startedAt',
		'finishedAt',
		'machine',
		'port',
		'ended',
		'cut',
		'environment',
		'hostname',
		'nameServer',
		'exits',
		'process',
		'link',
		'volumes',
		'device',
		'memoryLimit',
		'startFailure'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'accessing' }
LPGuest class >> initName [
	"The file in the second archive that the kernel starts when I have a command."

	^ '.hypervisor-init'
]

{ #category : 'private' }
LPGuest >> aboveTheGuests: aBlock [
	"Evaluate aBlock in a process above the guests' tasks: this one, or else one made for it."

	| done result |
	Processor activeProcess priority > hypervisor guestPriority ifTrue: [ ^ aBlock value ].
	done := Semaphore new.
	[ [ result := aBlock value ] ensure: [ done signal ] ] forkAt: hypervisor guestPriority + 1.
	done wait.
	^ result
]

{ #category : 'accessing' }
LPGuest >> address [

	^ address ifNil: [
		  String streamContents: [ :stream |
			  stream
				  nextPutAll: '10.0.';
				  print: number // 256;
				  nextPut: $.;
				  print: number \\ 256 ] ]
]

{ #category : 'accessing' }
LPGuest >> address: aString [

	address := aString
]

{ #category : 'accessing' }
LPGuest >> command [

	^ command
]

{ #category : 'accessing' }
LPGuest >> command: anArrayOfStrings [
	"The command and its arguments, or nil for the /init of the initrd."

	command := anArrayOfStrings ifNotNil: [ anArrayOfStrings asArray ].
	process := command ifNotNil: [ self newProcess: command ]
]

{ #category : 'accessing' }
LPGuest >> commandLine [
	"The kernel's command line. The console is quiet about the kernel (loglevel=0), so what
	is read from it is what the programs wrote, after the kernel's first two lines, written
	before it has read this; kernelOptions: can say otherwise."

	^ String streamContents: [ :stream |
		  stream nextPutAll: 'console=pharo loglevel=0'.
		  network ifNotNil: [
			  stream
				  nextPutAll: ' ip=';
				  nextPutAll: self address;
				  nextPutAll: '::';
				  nextPutAll: (gateway ifNil: [ '' ]);
				  nextPutAll: ':255.255.0.0:';
				  nextPutAll: self hostname;
				  nextPutAll: ':eth0:off' ].
		  command ifNotNil: [
			  stream
				  nextPutAll: ' hostname=';
				  nextPutAll: self hostname;
				  nextPutAll: ' rdinit=/';
				  nextPutAll: self class initName ].
		  kernelOptions ifNotNil: [
			  stream
				  space;
				  nextPutAll: kernelOptions ] ]
]

{ #category : 'accessing' }
LPGuest >> console [

	^ console
]

{ #category : 'accessing' }
LPGuest >> createdAt [

	^ createdAt
]

{ #category : 'private' }
LPGuest >> ended: aCode failure: anError [
	"My machine has ended, by itself with aCode or with anError."

	exitCode := cut
		            ifTrue: [ 137 ]
		            ifFalse: [
			            anError
				            ifNil: [ aCode ifNil: [ 0 ] ]
				            ifNotNil: [ (self exitCodeFrom: anError) ifNil: [
					                            failure := anError.
					                            255 ] ] ].
	port ifNotNil: [ network disconnect: port ].
	port := nil.
	machine := nil.
	startFailure := process ifNotNil: [ process failure ].
	finishedAt := DateAndTime now.
	state := #exited.
	link ifNotNil: [ link close ].
	link := nil.
	"Of a command that was still waiting for the volumes."
	process ifNotNil: [ process ended: exitCode ].
	self volumes do: [ :each | each close ].
	console close.
	exits := exits + 1.
	"Signalled before the announcement, so that who hears it can send me wait."
	ended signal.
	hypervisor guestExited: self
]

{ #category : 'private' }
LPGuest >> exitCodeFrom: anError [
	"When the first program of a machine ends, the kernel panics and says with what status.
	Answer the exit code that a shell would report for it, or nil when anError is not that."

	| text start status |
	(anError isKindOf: LPKernelPanic) ifFalse: [ ^ nil ].
	text := anError messageText.
	(text beginsWith: 'Attempted to kill init!') ifFalse: [ ^ nil ].
	start := text findString: 'exitcode=0x'.
	start = 0 ifTrue: [ ^ nil ].
	status := Integer readFrom: (text copyFrom: start + 11 to: start + 18) asUppercase base: 16.
	^ (status bitAnd: 127) = 0
		  ifTrue: [ (status bitShift: -8) bitAnd: 255 ]
		  ifFalse: [ 128 + (status bitAnd: 127) ]
]

{ #category : 'accessing' }
LPGuest >> environment [

	^ environment ifNil: [ #(  ) ]
]

{ #category : 'accessing' }
LPGuest >> environment: aCollectionOfStrings [
	"Variables for the command, and for the other programs that are started in the guest, each
	as NAME=VALUE, or as NAME alone to take one away. Without a command they mean nothing."

	environment := aCollectionOfStrings ifNotNil: [ aCollectionOfStrings asArray ]
]

{ #category : 'accessing' }
LPGuest >> exits [
	"How often my machine has ended."

	^ exits
]

{ #category : 'accessing' }
LPGuest >> hostname [
	"What the machine calls itself: my name unless set."

	^ hostname ifNil: [ name ]
]

{ #category : 'accessing' }
LPGuest >> hostname: aString [

	hostname := aString
]

{ #category : 'accessing' }
LPGuest >> nameServer: anAddress [
	"The name server that the command finds in /etc/resolv.conf."

	nameServer := anAddress
]

{ #category : 'accessing' }
LPGuest >> output [
	"What the programs wrote: the console without what came before the command of each
	boot."

	^ (console outputFrom: 0) value
]

{ #category : 'accessing' }
LPGuest >> exitCode [
	"nil until the guest has ended."

	^ exitCode
]

{ #category : 'accessing' }
LPGuest >> failure [
	"The error that the machine stopped with, when exitCode is 255; nil otherwise."

	^ failure
]

{ #category : 'accessing' }
LPGuest >> finishedAt [

	^ finishedAt
]

{ #category : 'accessing' }
LPGuest >> gateway: anAddress [

	gateway := anAddress
]

{ #category : 'accessing' }
LPGuest >> hardwareAddress [

	^ ByteArray with: 2 with: 0 with: 0 with: 0 with: number // 256 with: number \\ 256
]

{ #category : 'initialization' }
LPGuest >> initialize [

	super initialize.
	console := LPGuestConsole new.
	state := #created.
	exits := 0.
	createdAt := DateAndTime now.
	ended := Semaphore new.
	cut := false
]

{ #category : 'accessing' }
LPGuest >> initrd [

	^ initrd
]

{ #category : 'accessing' }
LPGuest >> initrd: aByteArray [

	initrd := aByteArray
]

{ #category : 'private' }
LPGuest >> initrdToBoot [
	"The initrd as given, or with the agent that runs my command behind it."

	| base archive |
	base := initrd ifNil: [ #[  ] ].
	command ifNil: [ ^ base ].
	archive := LPCpioArchive new.
	#( 'dev' 'dev/pts' 'proc' ) do: [ :each | archive addDirectory: each ].
	#( #( 'console' 5 1 ) #( 'tty' 5 0 ) #( 'ptmx' 5 2 ) #( 'null' 1 3 ) #( 'zero' 1 5 ) #( 'full' 1 7 ) #( 'random' 1 8 ) #( 'urandom' 1 9 ) )
		do: [ :each | archive addCharacterDevice: 'dev/' , each first major: each second minor: each third ].
	nameServer ifNotNil: [
		archive
			addDirectory: 'etc';
			addFile: 'etc/resolv.conf' contents: ('nameserver ' , nameServer , String lf) asByteArray ].
	device ifNotNil: [ archive addCharacterDevice: 'dev/kvm' major: 10 minor: 232 ].
	archive addExecutable: self class initName contents: hypervisor agent.
	^ base , (ByteArray new: 4 - (base size \\ 4) \\ 4) , archive contents
]

{ #category : 'testing' }
LPGuest >> isRunning [

	^ state == #running
]

{ #category : 'accessing' }
LPGuest >> kernelOptions: aString [
	"More for the end of the kernel's command line."

	kernelOptions := aString
]

{ #category : 'stopping' }
LPGuest >> kill [
	"Cut the power. Answer the exit code."

	state == #running ifFalse: [ ^ exitCode ].
	self aboveTheGuests: [
		(machine notNil and: [ machine isRunning ]) ifTrue: [
			cut := true.
			machine stop ] ].
	^ self wait
]

{ #category : 'accessing' }
LPGuest >> name [

	^ name
]

{ #category : 'accessing' }
LPGuest >> network [

	^ network
]

{ #category : 'accessing' }
LPGuest >> network: aSwitch [

	network := aSwitch
]

{ #category : 'private' }
LPGuest >> newMachine [
	"A machine set up to boot me, not started."

	| new |
	new := hypervisor kernelClass new.
	new
		taskPriority: hypervisor guestPriority;
		loader: hypervisor loader;
		output: (command ifNil: [ console ] ifNotNil: [ link := (LPAgentLink on: self) machine: new ]);
		commandLine: self commandLine;
		initrd: self initrdToBoot.
	memoryLimit ifNotNil: [ new userLimit: memoryLimit ].
	device ifNotNil: [ new kvm: device value ].
	network ifNotNil: [
		| card |
		card := LPNetworkDevice hardwareAddress: self hardwareAddress.
		new networkDevice: card.
		port := network connect: card named: name ].
	^ new
]

{ #category : 'accessing' }
LPGuest >> number [
	"1 for the first guest of my hypervisor. My addresses on a network come from it."

	^ number
]

{ #category : 'printing' }
LPGuest >> printOn: aStream [

	super printOn: aStream.
	aStream << ' ' << name << ' ' << state.
	exitCode ifNotNil: [
		aStream
			space;
			print: exitCode ]
]

{ #category : 'stopping' }
LPGuest >> remove [
	"Take me out of my hypervisor. Not while I run: kill first."

	hypervisor remove: self
]

{ #category : 'private' }
LPGuest >> removed [

	state := #removed.
	"For who waits for an end that cannot come now."
	ended signal
]

{ #category : 'private' }
LPGuest >> setHypervisor: aHypervisor name: aString number: anInteger [

	hypervisor := aHypervisor.
	name := aString.
	number := anInteger
]

{ #category : 'starting' }
LPGuest >> start [
	"Boot a new machine and return at once."

	| new |
	(state == #running or: [ state == #removed ]) ifTrue: [ ^ LPHypervisorError signal: name , ' is ' , state ].
	(command notNil and: [ hypervisor agent isNil ]) ifTrue: [ ^ LPHypervisorError signal: 'A command needs the agent of the hypervisor' ].
	"Of a guest that has run, a new one."
	self process.
	new := self newMachine.
	state == #exited ifTrue: [ ended := Semaphore new ].
	machine := new.
	state := #running.
	startedAt := DateAndTime now.
	exitCode := finishedAt := failure := nil.
	cut := false.
	command ifNil: [ console open ] ifNotNil: [
		console openForProgram.
		startFailure := nil.
		self volumes
			ifEmpty: [ process startOver: link ]
			ifNotEmpty: [
				[ self startWithVolumes ] forkAt: hypervisor guestPriority + 1 named: 'volumes of ' , name ] ].
	hypervisor guestStarted: self.
	new start: 'start_kernel' withArguments: #(  ).
	[ self watch: new ] forkAt: new clockPriority named: 'linux guest ' , name
]

{ #category : 'stopping' }
LPGuest >> signal: aNumber [
	"Ask the command to take the signal of this number. It does when it has a handler for it;
	9, for which there can be none, cuts the power. Without a command nothing happens."

	state == #running ifFalse: [ ^ self ].
	aNumber = 9 ifTrue: [ ^ self kill ].
	command ifNotNil: [ process signal: aNumber ]
]

{ #category : 'accessing' }
LPGuest >> startedAt [

	^ startedAt
]

{ #category : 'accessing' }
LPGuest >> state [

	^ state
]

{ #category : 'stopping' }
LPGuest >> stop [
	"Ask to stop, and cut the power ten seconds later. Answer the exit code."

	^ self stopTimeoutSeconds: 10
]

{ #category : 'accessing' }
LPGuest >> stopRequest [

	^ stopRequest ifNil: [ 'exit' ]
]

{ #category : 'accessing' }
LPGuest >> stopRequest: aString [
	"The line typed on the console to ask a guest without a command to stop."

	stopRequest := aString
]

{ #category : 'stopping' }
LPGuest >> stopTimeoutSeconds: aNumber [
	"Ask to stop, and cut the power when the guest has not ended after aNumber seconds.
	Answer the exit code."

	state == #running ifFalse: [ ^ exitCode ].
	aNumber > 0 ifTrue: [
		command ifNil: [ self type: self stopRequest , String lf ] ifNotNil: [ process signal: 15 ].
		(self waitTimeoutSeconds: aNumber) ifNotNil: [ :code | ^ code ] ].
	^ self kill
]

{ #category : 'console' }
LPGuest >> type: aString [
	"As if aString were typed on the console, which takes it as UTF-8. With a command it is the
	input of the command."

	state == #running ifFalse: [ ^ LPHypervisorError signal: name , ' is not running' ].
	command ifNotNil: [ ^ process type: aString ].
	self aboveTheGuests: [ machine ifNotNil: [ machine type: aString utf8Encoded ] ]
]

{ #category : 'waiting' }
LPGuest >> wait [
	"Wait until the guest has ended and answer its exit code."

	ended wait.
	ended signal.
	^ exitCode
]

{ #category : 'waiting' }
LPGuest >> waitForExits: aNumber milliseconds: aTime [
	"Wait until my machine has ended this many times, or until I am removed, for no longer
	than aTime; answer whether that happened. exits + 1 is the next end, also when I am not
	running."

	| deadline left |
	deadline := Time millisecondClockValue + aTime.
	[ exits >= aNumber or: [ state == #removed ] ] whileFalse: [
		left := deadline - Time millisecondClockValue.
		left <= 0 ifTrue: [ ^ false ].
		state == #exited
			ifTrue: [ (Delay forMilliseconds: (left min: 20)) wait ]
			ifFalse: [ (ended waitTimeoutMilliseconds: left) ifFalse: [ ended signal ] ] ].
	^ true
]

{ #category : 'waiting' }
LPGuest >> waitTimeoutSeconds: aNumber [
	"wait, for no longer than aNumber seconds. nil when the guest is still running then."

	| semaphore |
	semaphore := ended.
	(semaphore waitTimeoutMilliseconds: (aNumber * 1000) asInteger) ifTrue: [ ^ nil ].
	semaphore signal.
	^ exitCode
]

{ #category : 'private' }
LPGuest >> watch: aMachine [
	"In a process above the guests: wait for the machine's end and record it."

	| code error |
	[ code := aMachine wait ]
		on: LPMachineError
		do: [ :signalled |
			error := signalled cause.
			signalled return: nil ].
	self ended: code failure: error
]

{ #category : 'programs' }
LPGuest >> newProcess: anArrayOfStrings [
	"Another program for me to run, not started."

	^ LPGuestProcess on: self command: anArrayOfStrings
]

{ #category : 'programs' }
LPGuest >> process [
	"The command as a process: of the boot that is on, or else of the next one. nil without a
	command."

	process ifNil: [ ^ nil ].
	(state ~~ #running and: [ process state ~~ #created ]) ifTrue: [ process := process copyToStart ].
	process console: console.
	^ process
]

{ #category : 'programs' }
LPGuest >> startProcess: aProcess [

	(state == #running and: [ link notNil ]) ifFalse: [ ^ LPHypervisorError signal: name , ' is not running a command' ].
	aProcess startOver: link
]

{ #category : 'files' }
LPGuest >> addVolume: anLPGuestVolume [
	"Before start."

	volumes := self volumes copyWith: anLPGuestVolume
]

{ #category : 'accessing' }
LPGuest >> kvm: aBlockOrNil [
	"Give the programs /dev/kvm: aBlock answers what the machine of each boot takes, an LPKvm.
	The kernel needs its driver (CONFIG_PHARO_KVM)."

	device := aBlockOrNil
]

{ #category : 'accessing' }
LPGuest >> memoryLimit [

	^ memoryLimit
]

{ #category : 'accessing' }
LPGuest >> memoryLimit: aNumberOfBytesOrNil [
	"A program that asks for more than is left is told that there is none. The memory of the
	kernel, where the files are, is not part of it."

	memoryLimit := aNumberOfBytesOrNil
]

{ #category : 'accessing' }
LPGuest >> startFailure [
	"Why the command of the last boot could not be started, or nil."

	^ startFailure
]

{ #category : 'private' }
LPGuest >> startWithVolumes [
	"Mount what the command finds in place, then start it."

	| program boot |
	program := process.
	boot := link.
	self volumes do: [ :each |
		(each mountIn: self) ifNotNil: [ :reason |
			program failed: reason.
			^ self kill ] ].
	link == boot ifTrue: [ program startOver: boot ]
]

{ #category : 'files' }
LPGuest >> volumes [

	^ volumes ifNil: [ #(  ) ]
]

{ #category : 'starting' }
LPGuest >> waitStarted [
	"Wait until the command has been started or could not be. Answer nil, or why not."

	process ifNil: [ ^ nil ].
	^ process waitStarted
]

{ #category : 'accessing' }
LPGuest >> userMemorySize [
	"How many bytes the memories of my programs have now."

	| running |
	running := machine ifNil: [ ^ 0 ].
	^ (running userMemories ifNil: [ #(  ) ]) inject: 0 into: [ :sum :each | sum + each size ]
]
