"Translate the program named by LINUX_PHARO_PROGRAM without running it, write a line for
each of its functions to LINUX_PHARO_TABLE, and print how it went. See build.sh, count."
| out environment compiler module machineClass readTime translateTime rows sum functions table |
out := Stdio stdout.
environment := OSEnvironment current.
compiler := L2PModuleCompiler new.
compiler
	stubUnsupported: true;
	relativeData: true.
readTime := [ module := L2PBitcodeReader readFile: (environment at: 'LINUX_PHARO_PROGRAM') ] timeToRun.
translateTime := [ machineClass := compiler compile: module ] timeToRun.
functions := IdentityDictionary new.
module definedFunctions do: [ :each | functions at: (compiler selectorOf: each) put: each ].
"A method that keeps values outside its own temporaries begins by making the arrays for
them: the bytecode 231 and a size, then the bytecode that stores the array."
rows := (machineClass methods select: [ :each | functions includesKey: each selector ]) asArray collect: [ :method |
	        | position spilled function |
	        position := method initialPC.
	        spilled := 0.
	        [ (method at: position) = 231 and: [ (method at: position + 1) < 128 ] ] whileTrue: [
		        spilled := spilled + (method at: position + 1).
		        position := position + ((method at: position + 2) = 242 ifTrue: [ 4 ] ifFalse: [ 3 ]) ].
	        function := functions at: method selector.
	        {
		        function name.
		        function instructions size.
		        (method endPC - method initialPC + 1).
		        method numLiterals.
		        spilled.
		        ((compiler stubbedFunctions includes: function)
			         ifTrue: [ 'no' ]
			         ifFalse: [
				         (compiler partlyTranslatedFunctions includes: function)
					         ifTrue: [ 'in part' ]
					         ifFalse: [ 'yes' ] ]) } ].
table := (environment at: 'LINUX_PHARO_TABLE') asFileReference.
table ensureDelete.
table writeStreamDo: [ :file |
	file nextPutAll: 'function	instructions	bytes of bytecode	literals	values kept in arrays	translated'; lf.
	(rows sorted: [ :a :b | a third > b third ]) do: [ :row |
		row
			do: [ :each | file nextPutAll: each asString ]
			separatedBy: [ file tab ].
		file lf ] ].
sum := [ :index | (rows inject: 0 into: [ :total :row | total + (row at: index) ]) printString ].
out
	nextPutAll: 'functions: '; print: rows size;
	nextPutAll: '; translated in part: '; print: compiler partlyTranslatedFunctions size;
	nextPutAll: '; not translated: '; print: compiler stubbedFunctions size; lf;
	nextPutAll: 'instructions: '; nextPutAll: (sum value: 2);
	nextPutAll: '; bytes of bytecode: '; nextPutAll: (sum value: 3); lf;
	nextPutAll: 'functions with values kept in arrays: '; print: (rows count: [ :row | (row at: 5) > 0 ]);
	nextPutAll: '; with 128 or more: '; print: (rows count: [ :row | (row at: 5) > 127 ]);
	nextPutAll: '; the most: '; print: (rows inject: 0 into: [ :most :row | most max: (row at: 5) ]); lf;
	nextPutAll: 'methods with more than 255 literals: '; print: (rows count: [ :row | (row at: 4) > 255 ]);
	nextPutAll: '; with more than 17465 bytes of bytecode: '; print: (rows count: [ :row | (row at: 3) > 17465 ]);
	nextPutAll: '; the largest: '; print: (rows inject: 0 into: [ :most :row | most max: (row at: 3) ]); lf;
	nextPutAll: 'globals: '; print: module globals size;
	nextPutAll: '; data: '; print: machineClass dataSize; nextPutAll: ' bytes, ';
	print: machineClass dataRelocations size; nextPutAll: ' addresses in it'; lf;
	nextPutAll: 'reading: '; print: readTime asMilliSeconds;
	nextPutAll: ' ms; translating: '; print: translateTime asMilliSeconds; nextPutAll: ' ms'; lf; lf;
	nextPutAll: 'Not supported, most frequent first (count, what):'; lf.
(L2PUnsupported new entries: compiler unsupportedEntries) counts do: [ :each |
	out nextPutAll: (each value printString padLeftTo: 8); nextPutAll: '  '; nextPutAll: each key; lf ].
out lf; nextPutAll: 'Not translated as a whole (function, why):'; lf.
compiler partlyTranslatedFunctions , compiler stubbedFunctions do: [ :each |
	out nextPutAll: '  '; nextPutAll: each name; nextPutAll: '  '; nextPutAll: (', ' join: (compiler reasonsFor: each) asSet); lf ].
out lf; nextPutAll: 'Instructions and intrinsics, most frequent first:'; lf.
module opcodeCounts sortedCounts do: [ :each |
	out nextPutAll: (each key printString padLeftTo: 8); nextPutAll: '  '; nextPutAll: each value; lf ].
out flush.
Smalltalk exit: 0
!
