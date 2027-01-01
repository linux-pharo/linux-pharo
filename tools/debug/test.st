"Run the tests of LinuxPharo-Debugging. They need no kernel:
LLVM2PHARO_ROOT=... LINUX_PHARO_SRC=src pharo Pharo.image st $LLVM2PHARO_ROOT/scripts/load.st tools/debug/test.st"
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load: #( 'tests' ) ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| result |
result := LPKernelProbeTest suite run.
Stdio stdout nextPutAll: result printString; lf; flush.
Smalltalk exit: (result hasPassed ifTrue: [ 0 ] ifFalse: [ 1 ])
!
