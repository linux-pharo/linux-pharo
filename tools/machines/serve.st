"Answer the docker command for machines of this kernel, until the process is ended. The
image 'busybox' is the initial RAM file system that many.sh builds, with a shell. For
serve.sh, after kernel.st."
| server port |
port := (OSEnvironment current at: 'LINUX_PHARO_DOCKER_PORT' ifAbsent: [ '2375' ]) asInteger.
server := LPDockerServer on: (Smalltalk at: #LPMachines).
server
	addImage: 'busybox' initrd: (Smalltalk at: #LPInitrd) command: #( 'sh' );
	port: port.
((OSEnvironment current at: 'LINUX_PHARO_IMAGES' ifAbsent: [ '' ]) substrings: ' ') do: [ :each |
	server
		addImage: (each copyUpTo: $=)
		initrd: ((each copyAfter: $=) asFileReference binaryReadStreamDo: [ :stream | stream upToEnd ])
		command: #( 'sh' ) ].
"With the network, every machine is on a switch behind a gateway, through which docker run -p
publishes a port and machines reach the Internet."
(OSEnvironment current at: 'LINUX_PHARO_NETWORK' ifAbsent: [ '' ]) isEmpty ifFalse: [
	| switch gateway |
	switch := (Smalltalk at: #VSSwitch) new.
	gateway := (Smalltalk at: #VGGateway) new.
	switch connect: gateway named: 'gateway'.
	server network: switch gateway: gateway ].
server volumeRoots: ((OSEnvironment current at: 'LINUX_PHARO_VOLUMES' ifAbsent: [ '' ]) substrings: ':').
(OSEnvironment current at: 'LINUX_PHARO_KVM' ifAbsent: [ '' ]) isEmpty ifFalse: [ server kvm: [ (Smalltalk at: #LPKvm) new ] ].
server start.
Stdio stdout
	nextPutAll: '[serve] DOCKER_HOST=tcp://127.0.0.1:';
	nextPutAll: port printString;
	lf;
	flush.
Semaphore new wait
!
