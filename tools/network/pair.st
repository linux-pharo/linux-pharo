"Start two machines of one kernel, alpha with 10.0.0.1 and beta with 10.0.0.2, each on a
port of one switch, wait for the prompts of their shells and evaluate the script named by
LINUX_PHARO_SCRIPT. See pair.sh. The script finds in (Smalltalk at: #LPPair), a Dictionary:

	#switch             the VSSwitch
	#machines           'alpha' and 'beta' with their machines
	#type               a block: name, command. Types the command on that machine's console
	#wait               a block: name, seconds. Waits for that machine's prompt; answers
	                    what its console has shown since the last command was typed
	#run                both, one after the other: name, command, seconds

The exit status is the value of (Smalltalk at: #LPPairStatus ifAbsent: [ 0 ])."
[
Smalltalk at: #LPKernel ifAbsent: [
	Metacello new
		baseline: 'LinuxPharo';
		repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
		load: #( 'network' 'debugging' ) ] ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| environment kernel initrd switch machines consoles marks type wait |
environment := OSEnvironment current.
kernel := Smalltalk at: #LPKernel ifAbsent: [
	          L2PModuleCompiler new
		          memorySize: (environment at: 'LINUX_PHARO_MEMORY' ifAbsent: [ (64 * 1024 * 1024) printString ]) asInteger;
		          layoutFile: (environment at: 'LINUX_PHARO_SECTIONS');
		          machineSuperclass: LPKernelMachine;
		          stubUnsupported: true;
		          compile: (L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_BITCODE')) ].
initrd := (environment at: 'LINUX_PHARO_INITRD') asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ].
switch := VSSwitch new.
machines := OrderedDictionary new.
consoles := Dictionary new.
marks := Dictionary new.
#( 'alpha' 'beta' ) withIndexDo: [ :name :index |
	| machine device |
	machine := kernel new.
	device := LPNetworkDevice hardwareAddress: #[ 2 0 0 0 0 ] , (ByteArray with: index).
	device mtu: (environment at: 'LINUX_PHARO_MTU') asInteger.
	machine
		commandLine: 'console=pharo ip=10.0.0.' , index printString , ':::255.255.255.0:' , name , ':eth0:off';
		initrd: initrd;
		networkDevice: device;
		output: (consoles at: name put: (WriteStream on: String new)).
	marks at: name put: 0.
	switch connect: device named: name.
	machines at: name put: machine ].
type := [ :name :command |
        marks at: name put: (consoles at: name) position.
        (machines at: name) type: command , String lf ].
wait := [ :name :seconds |
        | console text end |
        console := consoles at: name.
        end := Time millisecondClockValue + (seconds * 1000).
        [
        text := console contents copyFrom: (marks at: name) + 1 to: console position.
        text endsWith: '# ' ] whileFalse: [
	        ((machines at: name) isRunning and: [ Time millisecondClockValue < end ]) ifFalse: [
		        Stdio stdout nextPutAll: '[pharo] no prompt from '; nextPutAll: name; nextPutAll: '; its console:'; lf; nextPutAll: console contents; lf; flush.
		        (machines at: name) isRunning ifFalse: [ (machines at: name) wait ].
		        Smalltalk exit: 1 ].
	        (Delay forMilliseconds: 50) wait ].
        text ].
Smalltalk at: #LPPair put: (Dictionary newFrom: {
			 (#switch -> switch).
			 (#machines -> machines).
			 (#type -> type).
			 (#wait -> wait).
			 (#run -> [ :name :command :seconds |
			  type value: name value: command.
			  wait value: name value: seconds ]) }).
[
machines do: [ :machine | machine start: 'start_kernel' withArguments: #(  ) ].
[
machines keysDo: [ :name | wait value: name value: 120 ].
(environment at: 'LINUX_PHARO_SCRIPT') asFileReference fileIn ]
	on: Error
	do: [ :error |
		Stdio stdout nextPutAll: error description; lf; nextPutAll: error signalerContext stackTraceString; lf; flush.
		Smalltalk exit: 1 ].
Smalltalk exit: (Smalltalk at: #LPPairStatus ifAbsent: [ 0 ]) ] forkAt: 75.
Semaphore new wait
!
