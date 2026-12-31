"Translate the program named by LINUX_PHARO_PROGRAM and run it on an LPFakeKernel. See run.sh."
[
(TonelReader on: (OSEnvironment current at: 'LINUX_PHARO_SRC') asFileReference fileName: 'LinuxPharo-User') version load ]
	on: Warning
	do: [ :warning | warning resume ].
!
| out environment kernel status |
out := Stdio stdout.
environment := OSEnvironment current.
kernel := LPFakeKernel new.
kernel trace: (environment at: 'LINUX_PHARO_TRACE' ifAbsent: [ '0' ]) = '1'.
[ kernel load: (L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_PROGRAM')) ]
	on: L2PReadError , L2PUnsupported
	do: [ :error |
		out nextPutAll: '[pharo] '; nextPutAll: error messageText; lf; flush.
		Smalltalk exit: 2 ].
status := [ kernel run: (environment at: 'LINUX_PHARO_ARGUMENTS') lines environment: #( 'HOME=/' 'TERM=linux' ) ]
	          on: Error
	          do: [ :error |
		          out lf; nextPutAll: '[pharo] stopped: '; nextPutAll: error description; lf; flush.
		          125 ].
status ifNil: [
	out nextPutAll: '[pharo] _start returned'; lf; flush.
	status := 125 ].
Smalltalk exit: status
!
