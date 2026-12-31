| out probe cases mems time rows big huge other |
out := WriteStream on: String new.
UndefinedObject compile: 'probeRead: m at: a
	^ m uint32AtOffset: a' classified: 'probe'.
UndefinedObject compile: 'benchRead: m count: n
	| s |
	s := 0.
	1 to: n do: [ :i | s := s + (m uint32AtOffset: (i bitAnd: 4092)) ].
	^ s' classified: 'probe'.
UndefinedObject compile: 'benchEmpty: m count: n
	| s |
	s := 0.
	1 to: n do: [ :i | s := s + (i bitAnd: 4092) ].
	^ s' classified: 'probe'.
UndefinedObject compile: 'benchChase: m count: n
	| a |
	a := 0.
	1 to: n do: [ :i | a := m uint32AtOffset: a ].
	^ a' classified: 'probe'.
UndefinedObject compile: 'benchEmptyChase: m count: n
	| a |
	a := 0.
	1 to: n do: [ :i | a := a + 4 bitAnd: 4092 ].
	^ a' classified: 'probe'.
big := (ByteArray new: 4096) pinInMemory; yourself.
0 to: 4092 by: 4 do: [ :a | big uint32AtOffset: a put: (a + 4 bitAnd: 4092) ].
other := ByteArray newAnonymousSubclass new: 4096.
0 to: 4092 by: 4 do: [ :a | other uint32AtOffset: a put: (a + 4 bitAnd: 4092) ].
time := [ :block | | best | best := SmallInteger maxVal. 5 timesRepeat: [ | t | t := Time microsecondClockValue. block value. best := best min: Time microsecondClockValue - t ]. best ].
rows := {
	'read' -> [ nil benchRead: big count: 20000000 ].
	'empty' -> [ nil benchEmpty: big count: 20000000 ].
	'chase' -> [ nil benchChase: big count: 20000000 ].
	'emptyChase' -> [ nil benchEmptyChase: big count: 20000000 ].
	'readOtherClass' -> [ nil benchRead: other count: 20000000 ].
	'chaseOtherClass' -> [ nil benchChase: other count: 20000000 ] }.
rows do: [ :row | out nextPutAll: 'answer '; nextPutAll: row key; space; print: row value value; cr ].
2 timesRepeat: [ rows do: [ :row | out nextPutAll: 'bench '; nextPutAll: row key; nextPutAll: ' us/20M '; print: (time value: row value); cr ] ].
probe := [ :m :a | | r |
	r := nil.
	1 to: 4 do: [ :k | r := [ (nil probeRead: m at: a) printString ] on: Error do: [ :e | e class name , ' ' , (e messageText ifNil: [ '' ]) ] ].
	r ].
mems := OrderedCollection new.
#( 0 3 4 7 8 9 16 2040 2041 4096 ) do: [ :size | | m |
	m := ByteArray new: size.
	1 to: size do: [ :i | m at: i put: (i * 37 + 200) \\ 256 ].
	mems add: m ].
huge := ByteArray new: 1 << 20.
1 to: huge size do: [ :i | huge at: i put: 255 - (i \\ 7) ].
mems add: huge.
mems do: [ :m |
	cases := { 0. 1. 3. m size - 5. m size - 4. m size - 3. m size - 1. m size. m size + 1. -1. -4. SmallInteger maxVal. SmallInteger minVal. 1 << 62. nil. 1.5. 'x' }.
	cases do: [ :a |
		out nextPutAll: 'size '; print: m size; nextPutAll: ' at '; print: a; nextPutAll: ' -> '; nextPutAll: (probe value: m value: a); cr ] ].
{ nil. 3. 'abcdefgh'. #sym. (ByteArray newAnonymousSubclass new: 16) atAllPut: 200; yourself. (Array new: 8). 1.5. (WordArray new: 4). Object new } do: [ :r |
	{ 0. 4. 12. 13 } do: [ :a |
		out nextPutAll: 'receiver '; nextPutAll: r class name; nextPutAll: ' at '; print: a; nextPutAll: ' -> '; nextPutAll: (probe value: r value: a); cr ] ].
2 timesRepeat: [ rows do: [ :row | out nextPutAll: 'benchAfterFailures '; nextPutAll: row key; nextPutAll: ' us/20M '; print: (time value: row value); cr ] ].
out contents
