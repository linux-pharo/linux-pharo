"Translate the programs named by LINUX_PHARO_PROGRAMS, one path per line, and write each as
a method file of the same name into the directory LINUX_PHARO_OUT. See method-files.sh."
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://' , (OSEnvironment current at: 'LINUX_PHARO_SRC');
	load ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
| out environment directory |
out := Stdio stdout.
environment := OSEnvironment current.
directory := (environment at: 'LINUX_PHARO_OUT') asFileReference.
(environment at: 'LINUX_PHARO_PROGRAMS') lines do: [ :path |
	| module compiler programClass size started |
	started := Time millisecondClockValue.
	module := [ L2PBitcodeReader readFile: path ]
		          on: L2PReadError
		          do: [ :error | error return: nil ].
	(module notNil and: [ module definedFunctions anySatisfy: [ :each | each name = '_start' ] ]) ifFalse: [
		out nextPutAll: path; nextPutAll: ': not LLVM bitcode with a function _start'; lf; flush.
		Smalltalk exit: 2 ].
	compiler := LPUserProgram translator.
	programClass := compiler compile: module.
	size := L2PMethodFileWriter new
		        information: (Dictionary new
				         at: 'producer' put: 'llvm2pharo';
				         at: 'source' put: path asFileReference basename;
				         at: 'pharo' put: SystemVersion current build printString;
				         yourself);
		        write: programClass toFile: (directory / path asFileReference basename) fullName.
	out
		nextPutAll: path asFileReference basename;
		nextPutAll: ': ';
		print: programClass methods size;
		nextPutAll: ' functions, ';
		print: compiler partlyTranslatedFunctions size;
		nextPutAll: ' stop at an instruction, ';
		print: compiler stubbedFunctions size;
		nextPutAll: ' stop when called; data ';
		print: programClass dataSize;
		nextPutAll: ' bytes, ';
		print: programClass dataRelocations size;
		nextPutAll: ' addresses in it; file ';
		print: size;
		nextPutAll: ' bytes; ';
		print: Time millisecondClockValue - started;
		nextPutAll: ' ms';
		lf;
		flush ].
Smalltalk exit: 0
!
