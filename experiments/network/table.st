"What a frame costs in the switch: from receive: to deliver:, with no machine at either end.
LLVM2PHARO_ROOT=... MININET_PHARO_PACKAGES=.../mininet-pharo/src pharo Pharo.image st $LLVM2PHARO_ROOT/scripts/load.st experiments/network/table.st"
[
Metacello new
	baseline: 'MininetPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'MININET_PHARO_PACKAGES');
	load: #( 'tests' ) ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| count frame |
count := 200000.
frame := ByteArray new: 60.
frame replaceFrom: 1 to: 14 with: #[ 2 0 0 0 0 2 2 0 0 0 0 1 8 0 ] startingAt: 1.
frame at: 15 put: 16r45; at: 24 put: 6.
#( 0 1 10 100 ) do: [ :added |
	| switch one two times packet lookup |
	switch := VSSwitch new.
	one := VSCollector new.
	two := VSCollector new.
	switch connect: one named: 1.
	switch connect: two named: 2.
	two send: #[ 2 0 0 0 0 1 2 0 0 0 0 2 8 0 ].
	"Rules that look at TCP's port and never match"
	1 to: added do: [ :index |
		switch addRule: ((VSRule priority: 100)
				 where: #destinationPort is: 1000 + index;
				 yourself) ].
	times := (1 to: 5) collect: [ :round |
		         | started |
		         two frames removeAll.
		         started := Time microsecondClockValue.
		         1 to: count do: [ :index | one send: frame ].
		         Time microsecondClockValue - started ].
	two frames size = count ifFalse: [ self error: 'frames were lost' ].
	packet := VSPacket bytes: frame from: switch ports first.
	lookup := (1 to: 5) collect: [ :round |
		          | started |
		          started := Time microsecondClockValue.
		          1 to: count do: [ :index | switch ruleFor: packet ].
		          Time microsecondClockValue - started ].
	Stdio stdout
		print: added;
		nextPutAll: ' added rules: ';
		nextPutAll: ((times asSortedCollection asArray at: 3) / count asFloat printShowingDecimalPlaces: 2);
		nextPutAll: ' us a frame, of which finding the rule ';
		nextPutAll: ((lookup asSortedCollection asArray at: 3) / count asFloat printShowingDecimalPlaces: 2);
		nextPutAll: ' us';
		lf;
		flush ].
Smalltalk exit: 0
!
