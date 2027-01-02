"Load the package LinuxPharo-Kvm with its tests and run them. LINUX_PHARO_SRC names src."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load: 'kvm-tests' ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| out result |
out := Stdio stdout.
result := (Smalltalk at: #LPKvmTest) suite run.
out << result printString; lf.
result skipped do: [ :each | out << 'skipped: ' << each printString; lf ].
result failures , result errors asArray do: [ :each |
	out << 'failed: ' << each printString; lf.
	[ each class new setTestSelector: each selector; runCase ]
		on: Exception
		do: [ :error |
			out << error description; lf.
			error signalerContext ifNotNil: [ :context | (context stack first: (context stack size min: 14)) do: [ :line | out << '  ' << line printString; lf ] ] ] ].
out flush.
(OSEnvironment current at: 'NEED_KVM' ifAbsent: [ '' ]) = '1' ifTrue: [
	result skipped ifNotEmpty: [ Smalltalk exit: 1 ] ].
Smalltalk exit: (result hasPassed ifTrue: [ 0 ] ifFalse: [ 1 ])
!
