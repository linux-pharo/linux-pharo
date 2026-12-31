| out names sizes fill show tryRead tryWrite values time rows big |
out := WriteStream on: String new.
names := #( uint8 int8 uint16 int16 uint32 int32 uint64 int64 ).
names do: [ :name |
	UndefinedObject compile: 'read_' , name , ': m at: a
	^ m ' , name , 'AtOffset: a' classified: 'probe'.
	UndefinedObject compile: 'write_' , name , ': m at: a put: v
	^ m ' , name , 'AtOffset: a put: v' classified: 'probe'.
	UndefinedObject compile: 'benchRead_' , name , ': m count: n
	| s |
	s := 0.
	1 to: n do: [ :i | s := s + (m ' , name , 'AtOffset: (i bitAnd: 4088)) ].
	^ s' classified: 'probe'.
	UndefinedObject compile: 'benchWrite_' , name , ': m count: n
	1 to: n do: [ :i | m ' , name , 'AtOffset: (i bitAnd: 4088) put: (i bitAnd: 127) ].
	^ m ' , name , 'AtOffset: 8' classified: 'probe' ].
UndefinedObject compile: 'benchCopy: m count: n
	1 to: n do: [ :i | m uint32AtOffset: (i bitAnd: 2044) + 2048 put: (m uint32AtOffset: (i bitAnd: 2044)) ].
	^ m uint32AtOffset: 2052' classified: 'probe'.
UndefinedObject compile: 'benchEmpty: m count: n
	| s |
	s := 0.
	1 to: n do: [ :i | s := s + (i bitAnd: 4088) ].
	^ s' classified: 'probe'.
show := [ :block | | r |
	r := nil.
	1 to: 4 do: [ :k | r := [ block value printString ] on: Error do: [ :e | e class name , ' ' , (e messageText ifNil: [ '' ]) ] ].
	r ].
fill := [ :size | | m |
	m := ByteArray new: size.
	1 to: size do: [ :i | m at: i put: (i * 37 + 200) \\ 256 ].
	m ].
sizes := #( 0 1 2 3 4 7 8 9 15 16 17 2040 2041 ).
names do: [ :name | | reader writer |
	reader := ('read_' , name , ':at:') asSymbol.
	writer := ('write_' , name , ':at:put:') asSymbol.
	sizes do: [ :size | | m |
		m := fill value: size.
		{ 0. 1. 2. size - 9. size - 8. size - 7. size - 5. size - 4. size - 3. size - 2. size - 1. size. size + 1. -1. -8. SmallInteger maxVal. SmallInteger minVal. 1 << 62. nil. 1.5 } do: [ :a |
			out nextPutAll: name; nextPutAll: ' size '; print: size; nextPutAll: ' read '; print: a; nextPutAll: ' -> ';
				nextPutAll: (show value: [ nil perform: reader with: m with: a ]); cr.
			out nextPutAll: name; nextPutAll: ' size '; print: size; nextPutAll: ' write '; print: a; nextPutAll: ' -> ';
				nextPutAll: (show value: [ nil perform: writer with: m with: a with: 77 ]); space; nextPutAll: (m size > 40 ifTrue: [ (m last: 20) hex ] ifFalse: [ m hex ]); cr ] ].
	values := { 0. 1. -1. 127. 128. 255. 256. -128. -129. 32767. 32768. 65535. 65536. -32768. -32769. (1 << 31) - 1. 1 << 31. (1 << 32) - 1. 1 << 32. (1 << 31) negated. (1 << 31) negated - 1.
		(1 << 60) - 1. 1 << 60. (1 << 60) negated. (1 << 60) negated - 1. (1 << 63) - 1. 1 << 63. (1 << 64) - 1. 1 << 64. (1 << 63) negated. (1 << 63) negated - 1. nil. 1.5. 'x'. $a. true }.
	values do: [ :v | | m |
		m := fill value: 24.
		out nextPutAll: name; nextPutAll: ' value '; print: v; nextPutAll: ' -> ';
			nextPutAll: (show value: [ nil perform: writer with: m with: 8 with: v ]); space; nextPutAll: m hex; space;
			nextPutAll: (show value: [ nil perform: reader with: m with: 8 ]); cr.
		#( uint64 int64 ) do: [ :wide |
			[ m perform: (wide , 'AtOffset:put:') asSymbol with: 8 with: v.
			out nextPutAll: name; nextPutAll: ' stored as '; nextPutAll: wide; space; print: v; nextPutAll: ' reads ';
				nextPutAll: (show value: [ nil perform: reader with: m with: 8 ]); cr ] on: Error do: [ :e | ] ] ].
	{ nil. 3. 'abcdefghijklmnop'. #sym. (ByteArray newAnonymousSubclass new: 16) atAllPut: 200; yourself. (Array new: 8). 1.5. (WordArray new: 4). Object new. ((fill value: 16) beReadOnlyObject; yourself) } do: [ :r |
		#( 0 8 9 ) do: [ :a |
			out nextPutAll: name; nextPutAll: ' receiver '; nextPutAll: r class name; nextPutAll: (r isReadOnlyObject ifTrue: [ ' read-only' ] ifFalse: [ '' ]); nextPutAll: ' at '; print: a; nextPutAll: ' -> ';
				nextPutAll: (show value: [ nil perform: reader with: r with: a ]); space;
				nextPutAll: (show value: [ nil perform: writer with: r with: a with: 5 ]); space;
				nextPutAll: (show value: [ nil perform: reader with: r with: a ]); cr ] ] ].
big := (ByteArray new: 4096) pinInMemory; yourself.
time := [ :block | | best | best := SmallInteger maxVal. 5 timesRepeat: [ | t | t := Time microsecondClockValue. block value. best := best min: Time microsecondClockValue - t ]. best ].
rows := OrderedCollection new.
rows add: 'empty' -> [ nil benchEmpty: big count: 20000000 ].
names do: [ :name |
	rows add: 'read_' , name -> [ nil perform: ('benchRead_' , name , ':count:') asSymbol with: big with: 20000000 ].
	rows add: 'write_' , name -> [ nil perform: ('benchWrite_' , name , ':count:') asSymbol with: big with: 20000000 ] ].
rows add: 'copy32' -> [ nil benchCopy: big count: 20000000 ].
rows do: [ :row | out nextPutAll: 'answer '; nextPutAll: row key; space; print: row value value; cr ].
2 timesRepeat: [ rows do: [ :row | out nextPutAll: 'bench '; nextPutAll: row key; nextPutAll: ' us/20M '; print: (time value: row value); cr ] ].
out contents
