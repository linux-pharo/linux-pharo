"Answer the docker command for machines of this kernel, until the process is ended. The
image 'busybox' is the initial RAM file system that many.sh builds, with a shell. For
serve.sh, after kernel.st."
| server port |
port := (OSEnvironment current at: 'LINUX_PHARO_DOCKER_PORT' ifAbsent: [ '2375' ]) asInteger.
server := LPDockerServer on: (LPHypervisor on: (Smalltalk at: #LPKernel)).
server
	addImage: 'busybox' initrd: (Smalltalk at: #LPInitrd) command: nil;
	port: port;
	start.
Stdio stdout
	nextPutAll: '[serve] DOCKER_HOST=tcp://127.0.0.1:';
	nextPutAll: port printString;
	lf;
	flush.
Semaphore new wait
!
