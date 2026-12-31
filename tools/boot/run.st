"Call start_kernel on the kernel kept in this image as the global LPKernel (run-image.sh),
as boot.st does after translating. The command line is in the global LPCommandLine and the
path of the initial RAM file system, or an empty string, in LPInitrd (run.sh)."
| out machineClass machine note status |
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
Smalltalk exit: status
!
