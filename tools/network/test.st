"Run the tests of VirtualSwitch. They need no kernel:
LLVM2PHARO_ROOT=... LINUX_PHARO_SRC=src pharo Pharo.image st $LLVM2PHARO_ROOT/scripts/load.st tools/network/test.st"
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load: #( 'VirtualSwitch-Tests' ) ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| result |
result := VSSwitchTest suite run.
Stdio stdout nextPutAll: result printString; lf.
(result failures asArray , result errors asArray) do: [ :each | Stdio stdout nextPutAll: each printString; lf ].
Stdio stdout flush.
Smalltalk exit: (result hasPassed ifTrue: [ 0 ] ifFalse: [ 1 ])
!
