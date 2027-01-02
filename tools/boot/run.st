"Call start_kernel on the kernel kept in this image as the global LPKernel (run-image.sh),
as boot.st does after translating. The command line is in the global LPCommandLine, the
path of the initial RAM file system, or an empty string, in LPInitrd, and the path of a
file whose bytes are typed on the console, or an empty string, in LPInput (run.sh).
LPDisks names the files of the disks, with colons between them, and
LPDiskRecord a file to write down what is done to them. LPSamples is the path of the file for a report of where the time went, or an empty string."
| out machineClass computer note status sampler record |
out := Stdio stdout.
note := [ :text | out nextPutAll: '[pharo] '; nextPutAll: text; lf; flush ].
machineClass := Smalltalk at: #LPKernel.
machineClass missingParts ifNotEmpty: [ :missing |
	note value: missing size printString , ' things the kernel needs are defined nowhere and stop it when called: '
		, (', ' join: missing) ].
computer := LPComputer new.
computer
	kernel: machineClass;
	commandLine: (Smalltalk at: #LPCommandLine).
(Smalltalk at: #LPInitrd) ifNotEmpty: [ :path |
	| bytes |
	bytes := path asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ].
	computer initrd: bytes.
	note value: 'initrd: ' , bytes size printString , ' bytes' ].
(Smalltalk at: #LPInput ifAbsent: [ '' ]) ifNotEmpty: [ :path |
	| bytes |
	bytes := path asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ].
	computer type: bytes , #[ 4 ].
	note value: 'typed ahead: ' , bytes size printString , ' bytes and the end-of-file key' ].
(Smalltalk at: #LPTerminal ifAbsent: [ false ]) ifTrue: [ computer input: Stdio stdin ].
(Smalltalk at: #LPDiskRecord ifAbsent: [ '' ]) ifNotEmpty: [ :path |
	path asFileReference ensureDelete.
	record := path asFileReference binaryWriteStream ].
((Smalltalk at: #LPDisks ifAbsent: [ '' ]) substrings: ':') do: [ :path |
	computer addDisk: (record
			 ifNil: [ LPDisk onFile: path ]
			 ifNotNil: [ (Smalltalk at: #LPRecordedDisk) onFile: path number: computer disks size record: record ]).
	note value: 'disk: ' , path , ', ' , (computer disks last sectors * 512) printString , ' bytes' ].
((Smalltalk at: #LPKvmWanted ifAbsent: [ false ]) and: [ Smalltalk includesKey: #LPKvm ]) ifTrue: [
	computer beforeStart: [ :machine | machine kvm: (Smalltalk at: #LPKvm) new ].
	note value: 'the host''s /dev/kvm is there for the programs' ].
(Smalltalk at: #LPNetworkWanted ifAbsent: [ false ]) ifTrue: [
	| gateway card |
	gateway := (Smalltalk at: #VGGateway) new.
	card := LPNetworkDevice hardwareAddress: #[ 2 0 0 0 0 1 ].
	card mtu: gateway mtu.
	(Smalltalk at: #VSCable) from: card to: gateway.
	computer networkDevice: card.
	note value: 'the network card''s cable leads to the gateway 10.0.2.2'.
	((Smalltalk at: #LPForward ifAbsent: [ '' ]) substrings: ' ') do: [ :pair |
		| ports |
		ports := (pair substrings: ':') collect: [ :each | each asInteger ].
		gateway forward: ports first to: '10.0.2.15' port: ports last.
		note value: '127.0.0.1:' , ports first printString , ' leads to its port ' , ports last printString ] ].
(Smalltalk at: #LPSamples ifAbsent: [ '' ]) ifNotEmpty: [
	computer beforeStart: [ :machine |
		sampler ifNotNil: [ sampler stop ].
		sampler := (Smalltalk at: #LPKernelSampler) on: machine.
		sampler start ] ].
computer beforeStart: [ :machine | note value: 'calling start_kernel' ].
status := computer powerOnWithNotesTo: note.
record ifNotNil: [ record close ].
sampler ifNotNil: [
	sampler stop.
	(Smalltalk at: #LPSamples) asFileReference ensureDelete; writeStreamDo: [ :stream | sampler reportOn: stream ] ].
Smalltalk exit: status
!
