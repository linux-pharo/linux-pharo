"
I load the Pharo side of linux-pharo: the classes a translated Linux kernel runs on.

They build on llvm2pharo (https://github.com/linux-pharo/llvm2pharo), which has to be loaded first: its runtime package to run a kernel, all of it to translate one or to start a user program from bitcode.

The group 'network' adds the switch between machines, which is a project of its own (https://github.com/linux-pharo/mininet-pharo). With a directory in the environment variable MININET_PHARO_PACKAGES it is loaded from there, which is how the scripts take the commit that versions.lock names; without one, the newest comes from GitHub.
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
			baseline: 'MininetPharo' with: [ spec repository: self mininetRepository ];
			package: 'LinuxPharo-Network' with: [ spec requires: #( 'LinuxPharo-User' 'MininetPharo' ) ].
		spec group: 'default' with: #( 'LinuxPharo-User' );
			group: 'debugging' with: #( 'LinuxPharo-Debugging' );
			group: 'network' with: #( 'LinuxPharo-Network' );
			group: 'tests' with: #( 'LinuxPharo-Debugging-Tests' ) ]
]

{ #category : 'accessing' }
BaselineOfLinuxPharo >> mininetRepository [
	"The minimal image has no OSEnvironment; it does not load the network either."

	| directory |
	directory := Smalltalk at: #OSEnvironment ifPresent: [ :environment |
		             environment current at: 'MININET_PHARO_PACKAGES' ifAbsent: [ nil ] ].
	^ directory
		  ifNil: [ 'github://linux-pharo/mininet-pharo:main/src' ]
		  ifNotNil: [ 'tonel://' , directory ]
]
