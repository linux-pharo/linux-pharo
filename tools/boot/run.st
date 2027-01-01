"Call start_kernel on the kernel kept in this image as the global LPKernel (run-image.sh),
as boot.st does after translating. The command line is in the global LPCommandLine, the
path of the initial RAM file system, or an empty string, in LPInitrd, and the path of a
file whose bytes are typed on the console, or an empty string, in LPInput (run.sh).
LPSamples is the path of the file for a report of where the time went, or an empty string."
| out machineClass machine note status sampler |
out := Stdio stdout.
note := [ :text | out nextPutAll: '[pharo] '; nextPutAll: text; lf; flush ].
machineClass := Smalltalk at: #LPKernel.
machineClass missingSelectors ifNotEmpty: [ :missing |
	note value: missing size printString , ' things the kernel needs are defined nowhere and stop it when called: '
		, (', ' join: (missing collect: [ :each | machineClass requiredSelectors at: each ])) ].
machine := machineClass new.
machine commandLine: (Smalltalk at: #LPCommandLine).
(Smalltalk at: #LPInitrd) ifNotEmpty: [ :path |
	machine initrd: (path asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ]).
	note value: 'initrd: ' , machine initrd size printString , ' bytes' ].
(Smalltalk at: #LPInput ifAbsent: [ '' ]) ifNotEmpty: [ :path |
	| bytes |
	bytes := path asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ].
	machine type: bytes , #[ 4 ].
	note value: 'typed ahead: ' , bytes size printString , ' bytes and the end-of-file key' ].
(Smalltalk at: #LPSamples ifAbsent: [ '' ]) ifNotEmpty: [
	sampler := (Smalltalk at: #LPKernelSampler) on: machine.
	sampler start ].
note value: 'calling start_kernel'.
status := [
          | code |
          code := machine boot.
          note value: (code
		           ifNil: [ 'start_kernel returned' ]
		           ifNotNil: [ 'the kernel halted with ' , code printString ]).
          0 ]
	          on: Error
	          do: [ :error |
		          out lf.
		          note value: 'stopped: ' , error description.
		          (machine cStackFrom: error signalerContext) do: [ :name | note value: '  in ' , name ].
		          1 ].
sampler ifNotNil: [
	sampler stop.
	(Smalltalk at: #LPSamples) asFileReference ensureDelete; writeStreamDo: [ :stream | sampler reportOn: stream ] ].
Smalltalk exit: status
!
