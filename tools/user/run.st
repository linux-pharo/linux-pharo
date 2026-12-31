"Translate the program named by LINUX_PHARO_PROGRAM and run it on an LPFakeKernel. See run.sh."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| out environment kernel status |
out := Stdio stdout.
environment := OSEnvironment current.
kernel := LPFakeKernel new.
kernel trace: (environment at: 'LINUX_PHARO_TRACE' ifAbsent: [ '0' ]) = '1'.
(kernel load: (environment at: 'LINUX_PHARO_PROGRAM') asFileReference binaryReadStream upToEnd) ifNil: [
	out nextPutAll: '[pharo] not a program this machine can load: LLVM bitcode or a method file, with a function _start'; lf; flush.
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
