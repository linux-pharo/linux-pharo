"Three machines on two switches. For pingall.sh, after kernel.st."
[
[
| net table |
net := VNNetwork new.
net hostMaker: [ :name :number | LPNetworkHost start: LPKernel name: name number: number initrd: LPInitrd ].
#( s1 s2 ) do: [ :name | net addSwitch: name ].
#( h1 h2 h3 ) do: [ :name | net addHost: name ].
net link: #h1 to: #s1; link: #h2 to: #s1; link: #h3 to: #s2.
(net link: #s1 to: #s2) delay: 10.
net pingAll.	"Once more: the first round also finds out who has which address"
table := net pingAll.
Stdio stdout nextPutAll: table printString; lf; lf; nextPutAll: ((net host: #h1) run: 'ping -c 3 10.0.0.3' timeout: 60); lf; flush.
Smalltalk exit: (table lost = 0 ifTrue: [ 0 ] ifFalse: [ 1 ]) ]
	on: Error
	do: [ :error |
		Stdio stdout nextPutAll: error description; lf; nextPutAll: error signalerContext stackTraceString; lf; flush.
		Smalltalk exit: 1 ] ] forkAt: 75.
Semaphore new wait
!
