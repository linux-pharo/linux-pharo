"TCP between two machines and, for comparison, over the loopback device of one of them.
For tools/network/pair.sh, with between.c as the program /bin/between; between.sh does all."
| pair run type out show switch before after |
pair := Smalltalk at: #LPPair.
run := pair at: #run.
type := pair at: #type.
switch := pair at: #switch.
out := Stdio stdout.
show := [ :title :text |
        (text lines select: [ :line | (line includesSubstring: 'MB/s') or: [ line includesSubstring: ' us' ] ]) do: [ :line |
	        out nextPutAll: title; nextPutAll: ': '; nextPutAll: line; lf; flush ] ].
type value: 'beta' value: 'between serve'.
run value: 'alpha' value: 'between serve &' value: 30.
(Delay forSeconds: 2) wait.
before := switch ports first framesIn.
show value: 'two machines' value: (run value: 'alpha' value: 'between 10.0.0.2' value: 120).
after := switch ports first framesIn.
show value: 'loopback' value: (run value: 'alpha' value: 'between 127.0.0.1' value: 120).
out nextPutAll: 'frames from alpha: '; print: after - before; lf.
(pair at: #machines) keysAndValuesDo: [ :name :machine |
	out nextPutAll: name; nextPutAll: ' lost '; print: machine networkDevice dropped; nextPutAll: ' frames'; lf ].
switch printTableOn: out.
out flush
