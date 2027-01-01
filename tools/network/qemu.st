"A project with a machine that runs Linux, a switch, and a cloud that leads to QEMU. For
qemu.sh, after kernel.st."
[
[
| environment out controller project alpha values hashes |
environment := OSEnvironment current.
out := Stdio stdout.
values := [ :pairs | OrderedDictionary newFrom: pairs ].
controller := NLController new.
(controller compute: 'local') nodeType: 'linux' madeBy: [ :name :properties |
	LPNetworkNode kernel: LPKernel initrd: LPInitrd name: name properties: properties ].
project := controller newProject: 'linux-and-qemu'.
(project
	 addNode: 'alpha'
	 type: 'linux'
	 properties: (values value: { ('address' -> '10.0.0.1'). ('mac_address' -> '02:00:00:00:00:01'). ('mtu' -> 65520) })) x: -200 y: 0.
project addNode: 's1' type: 'ethernet_switch' properties: (values value: { ('ports' -> 4) }).
(project
	 addNode: 'qemu'
	 type: 'cloud'
	 properties: (values value: {
				  ('ports_mapping' -> {
						   (values value: {
								    ('port_number' -> 0).
								    ('lport' -> (environment at: 'LAB_LPORT') asInteger).
								    ('rhost' -> '127.0.0.1').
								    ('rport' -> (environment at: 'LAB_RPORT') asInteger) }) }) })) x: 200 y: 0.
project link: 'alpha' to: 's1'; link: 's1' to: 'qemu'.

"alpha may send 64 KB in a frame, and the cable cuts that. What runs is read from the file."
project saveTo: (environment at: 'LAB_FILE') asFileReference.
controller close: project.
project := controller open: (environment at: 'LAB_FILE') asFileReference.
project start.
alpha := project node: 'alpha'.

"Ten minutes for QEMU to boot without the help of the processor"
[ | tries |
tries := 0.
[ (alpha ask: 'ping' with: #( '10.0.0.2' )) isNil ] whileTrue: [
	(tries := tries + 1) > 200 ifTrue: [ self error: 'The machine in QEMU does not answer' ] ] ] value.
out nextPutAll: '== the console of the machine in Pharo'; lf;
	nextPutAll: (alpha ask: 'run' with: #( 'ping -c 4 10.0.0.2' 60 )); lf;
	nextPutAll: (alpha ask: 'run' with: #( 'ping -c 1 -s 4000 10.0.0.2' 60 )); lf; flush.
alpha ask: 'run' with: #( 'dd if=/dev/urandom of=/sent bs=1024 count=1024 2>/dev/null' 60 ).
alpha ask: 'run' with: #( 'until nc 10.0.0.2 5000 < /sent; do sleep 1; done' 300 ).
alpha ask: 'run' with: #( 'nc -l -p 5001 > /back' 300 ).
hashes := alpha ask: 'run' with: #( 'sha256sum /sent /back' 120 ).
out nextPutAll: hashes; lf; nextPutAll: '== the switch'; lf;
	nextPutAll: ((project node: 's1') ask: 'table' with: #(  ));
	nextPutAll: '== the cable to QEMU'; lf;
	nextPutAll: (STONJSON toString: ((project node: 'qemu') ask: 'counts' with: #(  ))); lf; flush.
(Delay forSeconds: 3) wait.
hashes := hashes substrings select: [ :word | word size = 64 ].
controller close: project.
Smalltalk exit: ((hashes size = 2 and: [ hashes asSet size = 1 ]) ifTrue: [ 0 ] ifFalse: [ 1 ]) ]
	on: Error
	do: [ :error |
		Stdio stdout nextPutAll: error description; lf; nextPutAll: error signalerContext stackTraceString; lf; flush.
		Smalltalk exit: 1 ] ] forkAt: 75.
Semaphore new wait
!
