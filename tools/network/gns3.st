"A server that gns3-gui connects to, whose nodes of type linux are machines of this kernel
(LPGuestNode). For gns3.sh, after kernel.st."
| environment hypervisor controller server |
environment := [ :name :default | OSEnvironment current at: name ifAbsent: [ default ] ].
hypervisor := LPHypervisor on: LPKernel.
controller := NLController new.
(controller compute: 'local') nodeType: 'linux' madeBy: [ :name :properties |
	LPGuestNode hypervisor: hypervisor name: name properties: properties initrd: LPInitrd ].
server := NLGns3Server on: controller.
server
	port: (environment value: 'GNS3_PORT' value: '3080') asInteger;
	address: (environment value: 'GNS3_ADDRESS' value: '127.0.0.1');
	user: (environment value: 'GNS3_USER' value: 'admin');
	password: (environment value: 'GNS3_PASSWORD' value: nil);
	projectsDirectory: (environment value: 'GNS3_PROJECTS' value: nil) asFileReference.
[ server start ] on: Error do: [ :error |
	Stdio stderr nextPutAll: error messageText; lf; flush.
	Smalltalk exit: 1 ].
Stdio stdout
	nextPutAll: 'listening at ' , (environment value: 'GNS3_ADDRESS' value: '127.0.0.1') , ':' , server port printString; lf;
	nextPutAll: 'user ' , (environment value: 'GNS3_USER' value: 'admin'); lf.
(environment value: 'GNS3_PASSWORD' value: nil) ifNil: [
	Stdio stdout nextPutAll: 'password ' , server password; lf ].
Stdio stdout flush.
[ true ] whileTrue: [ 1 hour wait ]
