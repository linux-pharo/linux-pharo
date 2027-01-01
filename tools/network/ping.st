"Each machine pings the other; then a megabyte of random bytes goes from alpha to beta with
nc, and both say what its hash is. For pair.sh."
| pair run show hashIn pings sent received out |
pair := Smalltalk at: #LPPair.
run := pair at: #run.
out := Stdio stdout.
show := [ :name :text | text lines do: [ :line | out nextPutAll: name; nextPutAll: '| '; nextPutAll: line; lf ] ].
hashIn := [ :text | text substrings detect: [ :word | word size = 64 ] ifNone: [ nil ] ].
pings := #( ( 'alpha' '10.0.0.2' ) ( 'beta' '10.0.0.1' ) ) collect: [ :each |
	| text |
	text := run value: each first value: 'ping -c 4 ' , each second value: 60.
	show value: each first value: text.
	text includesSubstring: '4 packets received' ].
run value: 'alpha' value: 'dd if=/dev/urandom of=/sent bs=1024 count=1024 2>/dev/null' value: 60.
(pair at: #type) value: 'beta' value: 'nc -l -p 5000 > /received'.
run value: 'alpha' value: 'until nc 10.0.0.2 5000 < /sent; do sleep 1; done' value: 120.
(pair at: #wait) value: 'beta' value: 120.
sent := run value: 'alpha' value: 'ls -l /sent; sha256sum /sent' value: 120.
received := run value: 'beta' value: 'ls -l /received; sha256sum /received' value: 120.
show value: 'alpha' value: sent.
show value: 'beta' value: received.
(pair at: #switch) printTableOn: out.
out flush.
Smalltalk at: #LPPairStatus put: (((pings includes: false) not and: [
			 (hashIn value: sent) notNil and: [ (hashIn value: sent) = (hashIn value: received) ] ])
		 ifTrue: [ 0 ]
		 ifFalse: [ 1 ])
