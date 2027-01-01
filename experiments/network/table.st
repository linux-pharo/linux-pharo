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
| frame |
frame := ByteArray new: 60.
frame replaceFrom: 1 to: 14 with: #[ 2 0 0 0 0 2 2 0 0 0 0 1 8 0 ] startingAt: 1.
frame at: 15 put: 16r45; at: 24 put: 6.
"Added rules, and how many different sets of fields they look at"
#( #( 0 1 ) #( 1 1 ) #( 10 1 ) #( 100 1 ) #( 1000 1 ) #( 10 4 ) #( 100 4 ) #( 1000 4 ) ) do: [ :case |
	| switch one two times packet lookup count middle |
	switch := VSSwitch new.
	one := VSCollector new.
	two := VSCollector new.
	switch connect: one named: 1.
	switch connect: two named: 2.
	two send: #[ 2 0 0 0 0 1 2 0 0 0 0 2 8 0 ].
	"No rule matches, so each has to be ruled out."
	1 to: case first do: [ :index |
		| rule kind |
		rule := VSRule priority: 100.
		kind := index \\ case second.
		kind = 0 ifTrue: [ rule where: #destinationPort is: 1000 + index ].
		kind = 1 ifTrue: [ rule where: #sourceAddress is: 16r0A010000 + index ].
		kind = 2 ifTrue: [ rule where: #source is: 16r020000010000 + index; where: #etherType is: 16r0800 ].
		kind = 3 ifTrue: [ rule where: #destinationAddress is: 16r0A020000 + index; where: #protocol is: 6 ].
		switch addRule: rule ].
	count := 200000 // (case first // 10 max: 1).
	middle := [ :block |
	          times := (1 to: 5) collect: [ :round |
		                   | started |
		                   two frames removeAll.
		                   started := Time microsecondClockValue.
		                   1 to: count do: block.
		                   Time microsecondClockValue - started ].
	          ((times asSortedCollection asArray at: 3) / count asFloat) printShowingDecimalPlaces: 2 ].
	lookup := middle value: [ :index | one send: frame ].
	two frames size = count ifFalse: [ self error: 'frames were lost' ].
	packet := VSPacket bytes: frame from: switch ports first.
	Stdio stdout
		nextPutAll: case first printString , ' added rules of ' , case second printString , ' kinds: ' , lookup
			, ' us a frame, of which finding the rule ' , (middle value: [ :index | switch ruleFor: packet ]) , ' us';
		lf;
		flush ].
Smalltalk exit: 0
!
