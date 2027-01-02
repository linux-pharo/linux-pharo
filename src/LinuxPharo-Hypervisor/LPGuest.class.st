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

What to run. initrd is a cpio archive, not compressed. Without a command the kernel starts its /init. With one, I put a second archive behind yours with a script that becomes the first program (rdinit=): it runs the command with nothing to read and ends the machine with the command's exit status. The script needs /bin/sh in your archive. environment: gives the command variables, hostname: a name for HOSTNAME, and nameServer: a name server.

What it wrote. console holds every byte, also what the kernel and the script write before the command starts. output is what came after that, of each boot.

Asking to stop. stop types a line on the console and waits; when the machine has not ended in that time it cuts the power. For a command the line is one that the script above waits for: as the first program of a machine or of a container does, the command gets SIGTERM when it has a handler for it and nothing otherwise, and the power is cut after the time. signal: asks for another signal. Without a command it is 'exit', which ends a shell that is the first program. stopRequest: sets another line.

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
		'exits'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'accessing' }
LPGuest class >> commandFile [
	"Where the script of a guest with a command notes the process id of the command."

	^ '/dev/.linux-pharo-command'
]

{ #category : 'accessing' }
LPGuest class >> commandStarts [
	"The line that the script writes just before the command starts. output leaves out what
	was written up to it."

	^ 'linux-pharo: the command starts here'
]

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

	command := anArrayOfStrings ifNotNil: [ anArrayOfStrings asArray ]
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
				  nextPutAll: name;
				  nextPutAll: ':eth0:off' ].
		  command ifNotNil: [
			  stream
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
	finishedAt := DateAndTime now.
	state := #exited.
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
	"Variables for the command, each as NAME=VALUE, or as NAME alone to take one away. A name
	that sh cannot set is left out. Without a command they mean nothing."

	environment := aCollectionOfStrings ifNotNil: [ aCollectionOfStrings asArray ]
]

{ #category : 'accessing' }
LPGuest >> exits [
	"How often my machine has ended."

	^ exits
]

{ #category : 'accessing' }
LPGuest >> hostname: aString [
	"What the command finds in HOSTNAME."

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
	"The initrd as given, or with the script for my command behind it."

	| base script archive |
	base := initrd ifNil: [ #[  ] ].
	command ifNil: [ ^ base ].
	script := self script utf8Encoded.
	archive := LPCpioArchive new
		           addDirectory: 'dev';
		           addDirectory: 'proc';
		           addCharacterDevice: 'dev/console' major: 5 minor: 1;
		           addCharacterDevice: 'dev/null' major: 1 minor: 3;
		           addExecutable: self class initName contents: script;
		           contents.
	^ base , (ByteArray new: 4 - (base size \\ 4) \\ 4) , archive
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
		output: console;
		commandLine: self commandLine;
		initrd: self initrdToBoot.
	network ifNotNil: [
		| device |
		device := LPNetworkDevice hardwareAddress: self hardwareAddress.
		new networkDevice: device.
		port := network connect: device named: name ].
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
LPGuest >> patternForSignal: aNumber [
	"What grep finds in /proc/PID/status when the process has a handler for this signal: the
	bit of it in the hexadecimal mask SigCgt."

	| digit bit digits |
	digit := aNumber - 1 // 4.
	bit := aNumber - 1 \\ 4.
	digits := ((1 to: 15) select: [ :each | (each bitAnd: (1 bitShift: bit)) > 0 ])
		          collect: [ :each | '0123456789abcdef' at: each + 1 ] as: String.
	^ String streamContents: [ :stream |
		  stream
			  nextPutAll: '^SigCgt:.*[';
			  nextPutAll: digits;
			  nextPut: $].
		  digit timesRepeat: [ stream nextPut: $. ].
		  stream nextPut: $$ ]
]

{ #category : 'private' }
LPGuest >> quote: aString [
	"As sh takes it: one word, whatever is in it."

	^ '''' , (aString copyReplaceAll: '''' with: '''\''''') , ''''
]

{ #category : 'private' }
LPGuest >> script [
	"The first program of a guest with a command.

	It leaves a process that reads the console, for one thing only: the lines that ask the
	command to stop or to take a signal. Then it writes the line that output hides up to,
	and runs the command with nothing to read. The command gets a signal only when it has a
	handler for it, as the first program of a machine or of a container does.

	The command runs in the foreground: busybox's hush forgets the status of a program in
	the background that ends before it is waited for. The last line keeps the shell from
	becoming the command."

	^ String streamContents: [ :stream |
		  stream
			  nextPutAll: '#!/bin/sh'; lf;
			  nextPutAll: 'export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'; lf;
			  nextPutAll: '[ -e /proc/uptime ] || mount -t proc proc /proc 2>/dev/null'; lf;
			  nextPutAll: 'stty -echo </dev/console >/dev/null 2>&1'; lf.
		  nameServer ifNotNil: [
			  stream
				  nextPutAll: 'mkdir -p /etc 2>/dev/null; echo nameserver ';
				  nextPutAll: nameServer;
				  nextPutAll: ' >/etc/resolv.conf'; lf ].
		  stream
			  nextPutAll: '( while read -r word number pattern; do'; lf;
			  nextPutAll: '[ "$word" != '; nextPutAll: (self quote: self stopRequest);
			  nextPutAll: ' ] || { word=linux-pharo-signal; number=15; pattern='; nextPutAll: (self quote: (self patternForSignal: 15));
			  nextPutAll: '; }'; lf;
			  nextPutAll: '[ "$word" != linux-pharo-signal ] || { grep -q "$pattern" "/proc/$(cat ';
			  nextPutAll: self class commandFile;
			  nextPutAll: ')/status" 2>/dev/null && kill "-$number" "$(cat ';
			  nextPutAll: self class commandFile;
			  nextPutAll: ')"; }'; lf;
			  nextPutAll: 'done ) </dev/console >/dev/null 2>&1 &'; lf;
			  nextPutAll: 'echo '; nextPutAll: (self quote: self class commandStarts); lf;
			  nextPutAll: 'unset TERM'; lf;
			  nextPutAll: 'export HOME=/root'; lf.
		  hostname ifNotNil: [
			  stream
				  nextPutAll: 'export HOSTNAME='; nextPutAll: (self quote: hostname); lf ].
		  self environment do: [ :each | self writeVariable: each on: stream ].
		  stream
			  nextPutAll: '/bin/sh -c ''echo $$ >'; nextPutAll: self class commandFile;
			  nextPutAll: '; exec "$0" "$@"'' '.
		  command do: [ :each |
			  stream
				  nextPutAll: (self quote: each);
				  space ].
		  stream
			  nextPutAll: '</dev/null'; lf;
			  nextPutAll: 'exit $?'; lf ]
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
	new := self newMachine.
	state == #exited ifTrue: [ ended := Semaphore new ].
	machine := new.
	state := #running.
	startedAt := DateAndTime now.
	exitCode := finishedAt := failure := nil.
	cut := false.
	console openHidingUpTo: (command ifNotNil: [ self class commandStarts ]).
	hypervisor guestStarted: self.
	new start: 'start_kernel' withArguments: #(  ).
	[ self watch: new ] forkAt: new clockPriority named: 'linux guest ' , name
]

{ #category : 'stopping' }
LPGuest >> signal: aNumber [
	"Ask the command to take the signal of this number. It does when it has a handler for it;
	9, for which there is none, cuts the power. Without a command nothing happens."

	state == #running ifFalse: [ ^ self ].
	aNumber = 9 ifTrue: [ ^ self kill ].
	command ifNil: [ ^ self ].
	self type: 'linux-pharo-signal ' , aNumber printString , ' ' , (self patternForSignal: aNumber) , String lf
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

	^ stopRequest ifNil: [ command ifNil: [ 'exit' ] ifNotNil: [ 'linux-pharo-stop' ] ]
]

{ #category : 'accessing' }
LPGuest >> stopRequest: aString [
	"The line typed on the console to ask the guest to stop."

	stopRequest := aString
]

{ #category : 'stopping' }
LPGuest >> stopTimeoutSeconds: aNumber [
	"Ask to stop, and cut the power when the guest has not ended after aNumber seconds.
	Answer the exit code."

	state == #running ifFalse: [ ^ exitCode ].
	aNumber > 0 ifTrue: [
		self type: self stopRequest , String lf.
		(self waitTimeoutSeconds: aNumber) ifNotNil: [ :code | ^ code ] ].
	^ self kill
]

{ #category : 'console' }
LPGuest >> type: aString [
	"As if aString were typed on the console, which takes it as UTF-8."

	state == #running ifFalse: [ ^ LPHypervisorError signal: name , ' is not running' ].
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
LPGuest >> writeVariable: aString on: aStream [
	"NAME=VALUE is exported and NAME alone is unset, when sh can take the name."

	| equals name |
	equals := aString indexOf: $=.
	name := equals = 0 ifTrue: [ aString ] ifFalse: [ aString first: equals - 1 ].
	(name isNotEmpty and: [ name first isDigit not and: [ name allSatisfy: [ :each | each isAlphaNumeric or: [ each = $_ ] ] ] ])
		ifFalse: [ ^ self ].
	equals = 0
		ifTrue: [ aStream nextPutAll: 'unset '; nextPutAll: name; lf ]
		ifFalse: [
			aStream
				nextPutAll: 'export ';
				nextPutAll: name;
				nextPut: $=;
				nextPutAll: (self quote: (aString allButFirst: equals));
				lf ]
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
