"A machine that runs Linux behind a gateway of mininet-pharo (VGGateway): it fetches pages
from outside and serves one to outside. For gateway.sh, after kernel.st."
[
[
| environment out switch gateway host forward run ready done output start check url |
environment := OSEnvironment current.
out := Stdio stdout.
switch := VSSwitch new.
gateway := VGGateway new.
gateway mtu: (environment at: 'LINUX_PHARO_MTU') asInteger.
(environment at: 'GATEWAY_ALLOW' ifAbsent: [ nil ]) ifNotNil: [ :block | gateway policy allow: block ].
host := LPNetworkHost
	        kernel: LPKernel
	        name: 'alpha'
	        address: '10.0.2.15'
	        hardwareAddress: #[ 2 0 0 0 0 1 ]
	        initrd: LPInitrd
	        mtu: gateway mtu.
host gateway: gateway address.
switch connect: gateway named: 'gateway'; connect: host networkDevice named: 'alpha'.
host start.
host waitForPrompt: 120.

run := [ :command |
	| text |
	start := Time millisecondClockValue.
	text := host run: command timeout: 180.
	out nextPutAll: 'alpha# ' , text withUnixLineEndings; lf.
	out nextPutAll: '  (' , (Time millisecondClockValue - start) printString , ' ms)'; lf; flush.
	text ].
run value: 'mkdir -p /etc /www /tmp; echo nameserver 10.0.2.3 > /etc/resolv.conf'.
run value: 'ping -c 2 10.0.2.2'.

"Out: pages from the Internet (GATEWAY_URLS: url and hash, by spaces)."
check := true.
((environment at: 'GATEWAY_URLS') substrings: ' ') pairsDo: [ :address :hash |
	output := run value: 'wget -q -T 30 -O /tmp/page ' , address , ' && sha256sum /tmp/page'.
	(output includesSubstring: hash) ifFalse: [
		check := false.
		out nextPutAll: 'gateway: WRONG hash for ' , address; lf ] ].
"A name that does not exist, an address the machine may not reach, and a port of the
gateway where nothing is: the prompt has to come back."
run value: 'wget -q -T 5 -O /tmp/page http://nowhere.invalid/; echo status $?'.
run value: 'wget -q -T 5 -O /tmp/page http://169.254.169.254/; echo status $?'.
run value: 'wget -q -T 5 -O /tmp/page http://10.0.2.2:80/; echo status $?'.

"In: a server in the machine, reached by a port of this computer."
forward := gateway forward: (environment at: 'GATEWAY_PORT') asInteger to: '10.0.2.15' port: 80.
run value: 'echo hello from Linux in Pharo > /www/index.html; httpd -p 80 -h /www'.
ready := (environment at: 'GATEWAY_STATE') asFileReference / 'ready'.
done := (environment at: 'GATEWAY_STATE') asFileReference / 'done'.
ready writeStreamDo: [ :stream | stream nextPutAll: forward port printString ].
out nextPutAll: 'gateway: waiting for the client outside'; lf; flush.
[ done exists ] whileFalse: [ (Delay forMilliseconds: 200) wait ].
out nextPutAll: 'gateway: ' , gateway counts printString; lf; flush.
(Smalltalk at: #LPPairStatus put: (check ifTrue: [ 0 ] ifFalse: [ 1 ])) ]
	on: Error
	do: [ :error |
		Stdio stdout nextPutAll: error description; lf; nextPutAll: error signalerContext stackTraceString; lf; flush.
		Smalltalk exit: 1 ].
Smalltalk exit: (Smalltalk at: #LPPairStatus ifAbsent: [ 1 ]) ] forkAt: 75.
Semaphore new wait
