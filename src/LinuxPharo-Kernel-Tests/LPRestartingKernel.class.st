"
I stand in for a translated kernel in the tests of LPComputer and LPDisk. My start_kernel writes the command line and what its first disk begins with on the console, counts one more start in the first byte of the disk, and restarts the computer until that byte is 3. Then it does what the command line says: poweroff, return or fail.
"
Class {
	#name : 'LPRestartingKernel',
	#superclass : 'LPKernelMachine',
	#category : 'LinuxPharo-Kernel-Tests',
	#package : 'LinuxPharo-Kernel-Tests'
}

{ #category : 'instance creation' }
LPRestartingKernel class >> newMemory [

	^ ByteArray new: 4096
]

{ #category : 'calling' }
LPRestartingKernel >> call: aFunctionName withArguments: anArray [

	^ self perform: ('fn_' , aFunctionName) asSymbol
]

{ #category : 'host' }
LPRestartingKernel >> fn_pharo_do_irq: anInterrupt [

	^ 0
]

{ #category : 'host' }
LPRestartingKernel >> fn_start_kernel [

	| starts |
	self fn_pharo_host_disk_read: 0 _: 0 _: 1024 _: 512.
	starts := (memory at: 1025) + 1.
	memory at: 1025 put: starts.
	self fn_pharo_host_disk_write: 0 _: 0 _: 1024 _: 512.
	self fn_pharo_host_disk_flush: 0.
	self output nextPutAll: self commandLine , ' ' , starts printString , ';'.
	starts < 3 ifTrue: [ self fn_pharo_host_halt: 1 ].
	(self commandLine endsWith: 'poweroff') ifTrue: [ self fn_pharo_host_halt: 0 ].
	(self commandLine endsWith: 'fail') ifTrue: [ ^ LPKernelPanic new signal: 'no init found' ].
	^ 0
]

{ #category : 'accessing' }
LPRestartingKernel >> memory [

	^ memory
]
