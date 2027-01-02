"Run the tests of the hypervisor and of the Docker server. For check.sh."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load: #( 'LinuxPharo-Docker-Tests' ) ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| out suite result |
out := Stdio stdout.
suite := TestSuite new.
#( #LPHypervisorTest #LPFileServerTest #LPDockerServerTest ) do: [ :name | suite addTests: (Smalltalk at: name) suite tests ].
result := suite run.
out nextPutAll: result printString; lf; flush.
(result failures asArray , result errors asArray) do: [ :each |
	out nextPutAll: each printString; lf.
	[ each debug ] on: Error , TestFailure do: [ :error |
		out nextPutAll: error description; lf; nextPutAll: error signalerContext stackTraceString; lf ].
	out flush ].
Smalltalk exit: ((result failureCount + result errorCount) = 0 ifTrue: [ 0 ] ifFalse: [ 1 ])
!
