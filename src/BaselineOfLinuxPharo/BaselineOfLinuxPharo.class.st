"
I load the Pharo side of linux-pharo: the classes a translated Linux kernel runs on.

They build on llvm2pharo (https://github.com/linux-pharo/llvm2pharo), which has to be loaded first: its runtime package to run a kernel, all of it to translate one or to start a user program from bitcode.
"
Class {
	#name : 'BaselineOfLinuxPharo',
	#superclass : 'BaselineOf',
	#category : 'BaselineOfLinuxPharo',
	#package : 'BaselineOfLinuxPharo'
}

{ #category : 'baselines' }
BaselineOfLinuxPharo >> baseline: spec [

	<baseline>
	spec for: #common do: [
		spec
			package: 'LinuxPharo-Machine';
			package: 'LinuxPharo-Kernel' with: [ spec requires: #( 'LinuxPharo-Machine' ) ];
			package: 'LinuxPharo-User' with: [ spec requires: #( 'LinuxPharo-Kernel' ) ];
			package: 'LinuxPharo-Debugging' with: [ spec requires: #( 'LinuxPharo-User' ) ];
			package: 'LinuxPharo-Debugging-Tests' with: [ spec requires: #( 'LinuxPharo-Debugging' ) ];
			package: 'VirtualSwitch';
			package: 'VirtualSwitch-Tests' with: [ spec requires: #( 'VirtualSwitch' ) ].
		spec group: 'default' with: #( 'LinuxPharo-User' );
			group: 'debugging' with: #( 'LinuxPharo-Debugging' );
			group: 'network' with: #( 'LinuxPharo-User' 'VirtualSwitch' );
			group: 'tests' with: #( 'LinuxPharo-Debugging-Tests' 'VirtualSwitch-Tests' ) ]
]
