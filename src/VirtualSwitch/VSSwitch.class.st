"
I am an Ethernet switch: ports, and a table of rules that says what happens to a frame.

	switch := VSSwitch new.
	port := switch connect: aDevice named: 'one'.

aDevice answers deliver: (a frame for it) and link: (the port it gives its frames to, with receive:). See VSPort; I know nothing else of a device.

The table starts with one rule, of priority 0, that sends everything to all other ports. From each frame I learn by which port its sender is reached, and keep that as a rule of priority 1: for this destination, that port. Rules you add take part by their priority; anything above 1 goes before what I learn.

	switch addRule: ((VSRule priority: 100) where: #etherType is: 16r0806; yourself).	""drops ARP""

printTableOn: shows the table with what each rule has counted.

Everything about a frame happens in one process of mine, one frame after the other, so nothing here needs a lock. Devices hand their frames in from any process: receive:from: puts them into inbox, a ring. Adding to it is a read and a write with only primitives between them, and the VM changes processes only where a method is entered or at a backward jump, so two devices cannot take the same place. tail is written there and nowhere else, head only by my process.

My process runs at priority. It has to be above that of the devices' machines, or a busy machine keeps me from my work. It ends when nobody refers to me any more: the garbage collector takes us both.
"
Class {
	#name : 'VSSwitch',
	#superclass : 'Object',
	#instVars : [
		'ports',
		'rules',
		'learned',
		'inbox',
		'head',
		'tail',
		'arrived',
		'process',
		'later'
	],
	#category : 'VirtualSwitch',
	#package : 'VirtualSwitch'
}

{ #category : 'switching' }
VSSwitch >> after: aNumberOfMilliseconds do: aBlock [
	"For actions, in my process: evaluate aBlock in my process when the time has passed.
	Blocks with the same time keep their order."

	| due index |
	due := Time millisecondClockValue + aNumberOfMilliseconds.
	index := later size.
	[ index > 0 and: [ (later at: index) key > due ] ] whileTrue: [ index := index - 1 ].
	later add: due -> aBlock beforeIndex: index + 1
]

{ #category : 'table' }
VSSwitch >> addRule: aRule [
	"Behind the rules of the same priority. Answer aRule."

	| index copy |
	copy := rules asOrderedCollection.
	index := (copy findFirst: [ :each | each priority < aRule priority ]).
	index = 0 ifTrue: [ index := copy size + 1 ].
	copy add: aRule beforeIndex: index.
	rules := copy asArray.
	^ aRule
]

{ #category : 'ports' }
VSSwitch >> connect: aDevice named: aName [
	"Answer the new port that leads to aDevice."

	| port |
	port := VSPort new setSwitch: self device: aDevice name: aName.
	ports := ports copyWith: port.
	aDevice link: port.
	^ port
]

{ #category : 'ports' }
VSSwitch >> disconnect: aPort [
	"Forget aPort, and who was reached by it. Rules that were added and name it stay."

	aPort down.
	ports := ports copyWithout: aPort.
	learned := learned reject: [ :each | each actions first isOutputTo: aPort ]
]

{ #category : 'initialization' }
VSSwitch >> initialize [

	super initialize.
	ports := #(  ).
	rules := { (VSRule priority: 0) do: VSFlood new }.
	learned := Dictionary new.
	inbox := Array new: 1024.
	head := tail := 0.
	arrived := Semaphore new.
	later := OrderedCollection new.
	process := [ self loop ] newProcess.
	process
		priority: 75;
		name: 'virtual switch';
		resume
]

{ #category : 'table' }
VSSwitch >> learn: aPacket [
	"The sender is behind the port the packet came in by. An address with the lowest bit of
	its first byte set is for many receivers and never a sender."

	| source rule |
	source := aPacket source.
	rule := learned at: source ifAbsent: [
		        (source bitAnd: 16r010000000000) = 0 ifFalse: [ ^ self ].
		        learned at: source put: ((VSRule priority: 1)
				         where: #destination is: source;
				         do: (VSOutput to: aPacket inPort)) ].
	(rule actions first isOutputTo: aPacket inPort) ifFalse: [
		rule actions: { (VSOutput to: aPacket inPort) } ]
]

{ #category : 'switching' }
VSSwitch >> loop [
	"My process"

	[
	later
		ifEmpty: [ arrived wait ]
		ifNotEmpty: [
			arrived waitTimeoutMilliseconds: (later first key - Time millisecondClockValue max: 0) ].
	[ head < tail ] whileTrue: [ self switch: self nextPacket ].
	[ later isNotEmpty and: [ later first key <= Time millisecondClockValue ] ] whileTrue: [
		later removeFirst value value ] ] repeat
]

{ #category : 'switching' }
VSSwitch >> nextPacket [

	| index packet |
	index := head \\ inbox size + 1.
	packet := inbox at: index.
	inbox at: index put: nil.
	head := head + 1.
	^ packet
]

{ #category : 'ports' }
VSSwitch >> ports [

	^ ports
]

{ #category : 'printing' }
VSSwitch >> printTableOn: aStream [
	"The rules, the highest priority first, and the ports"

	self rules do: [ :each | aStream << each printString; lf ].
	ports do: [ :each |
		aStream << each printString << (each isUp ifTrue: [ '' ] ifFalse: [ ' (down)' ])
			<< ': in ' << each framesIn printString << ' frames, ' << each bytesIn printString
			<< ' bytes; out ' << each framesOut printString << ' frames, '
			<< each bytesOut printString << ' bytes; dropped ' << each dropped printString; lf ]
]

{ #category : 'accessing' }
VSSwitch >> priority: anInteger [
	"The priority of my process"

	process priority: anInteger
]

{ #category : 'switching' }
VSSwitch >> receive: aFrame from: aPort [
	"From a port, in any process. See my comment for why this needs no lock."

	| packet index |
	packet := VSPacket bytes: aFrame from: aPort.
	index := tail - head.
	index < inbox size
		ifTrue: [
			inbox at: tail \\ inbox size + 1 put: packet.
			tail := tail + 1 ]
		ifFalse: [ aPort countDropped ].
	arrived signal
]

{ #category : 'table' }
VSSwitch >> removeRule: aRule [

	rules := rules copyWithout: aRule
]

{ #category : 'table' }
VSSwitch >> ruleFor: aPacket [
	"The rule with the highest priority that matches. What I learned is found by the
	destination, without a look at each row; only added rules are tried one by one."

	| byDestination |
	byDestination := learned at: aPacket destination ifAbsent: [ nil ].
	rules do: [ :each |
		(byDestination notNil and: [ each priority <= byDestination priority ]) ifTrue: [ ^ byDestination ].
		(each matches: aPacket) ifTrue: [ ^ each ] ].
	^ byDestination
]

{ #category : 'table' }
VSSwitch >> rules [
	"The whole table, the highest priority first"

	^ (rules , learned values) asArray sort: [ :a :b | a priority >= b priority ]
]

{ #category : 'switching' }
VSSwitch >> switch: aPacket [
	"What happens to one frame"

	| rule port |
	port := aPacket inPort.
	(port isUp and: [ aPacket isWellFormed ]) ifFalse: [ ^ port countDropped ].
	port countIn: aPacket.
	self learn: aPacket.
	rule := self ruleFor: aPacket.
	rule ifNil: [ ^ self ].
	rule count: aPacket.
	rule actions do: [ :each | each apply: aPacket in: self ]
]
