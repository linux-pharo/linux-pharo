"
I load the Pharo side of linux-pharo: the classes a translated Linux kernel runs on.

They build on llvm2pharo (https://github.com/linux-pharo/llvm2pharo), which has to be loaded first: its runtime package to run a kernel, all of it to translate one or to start a user program from bitcode.

The group 'network' adds the switch between machines, which is a project of its own (https://github.com/linux-pharo/mininet-pharo). With a directory in the environment variable MININET_PHARO_PACKAGES it is loaded from there, which is how the scripts take the commit that versions.lock names; without one, the newest comes from GitHub.

The group 'lab' adds projects of nodes and links on top of that (https://github.com/linux-pharo/gns3-pharo), in the same way with GNS3_PHARO_PACKAGES. The group 'gns3' adds machines of a hypervisor as nodes that gns3-gui places, and the server it connects to.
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
			package: 'LinuxPharo-Kernel-Tests' with: [ spec requires: #( 'LinuxPharo-Kernel' ) ];
			package: 'LinuxPharo-User' with: [ spec requires: #( 'LinuxPharo-Kernel' ) ];
			package: 'LinuxPharo-Kvm' with: [ spec requires: #( 'LinuxPharo-User' ) ];
			package: 'LinuxPharo-Kvm-Tests' with: [ spec requires: #( 'LinuxPharo-Kvm' ) ];
			package: 'LinuxPharo-Debugging' with: [ spec requires: #( 'LinuxPharo-User' ) ];
			package: 'LinuxPharo-Debugging-Tests' with: [ spec requires: #( 'LinuxPharo-Debugging' ) ];
			package: 'LinuxPharo-Hypervisor' with: [ spec requires: #( 'LinuxPharo-User' ) ];
			package: 'LinuxPharo-Hypervisor-Tests' with: [ spec requires: #( 'LinuxPharo-Hypervisor' ) ];
			package: 'LinuxPharo-Docker' with: [ spec requires: #( 'LinuxPharo-Hypervisor' ) ];
			package: 'LinuxPharo-Docker-Tests' with: [ spec requires: #( 'LinuxPharo-Docker' 'LinuxPharo-Hypervisor-Tests' ) ];
			package: 'LinuxPharo-GNS3' with: [ spec requires: #( 'LinuxPharo-Hypervisor' ) ];
			package: 'LinuxPharo-GNS3-Tests' with: [ spec requires: #( 'LinuxPharo-GNS3' 'LinuxPharo-Hypervisor-Tests' ) ];
			baseline: 'MininetPharo' with: [ spec repository: self mininetRepository ];
			baseline: 'Gns3Pharo' with: [
				spec
					repository: self gns3Repository;
					loads: #( 'gns3' ) ];
			package: 'LinuxPharo-Network' with: [ spec requires: #( 'LinuxPharo-User' 'MininetPharo' ) ].
		spec group: 'default' with: #( 'LinuxPharo-User' );
			group: 'kvm' with: #( 'LinuxPharo-Kvm' );
			group: 'kvm-tests' with: #( 'LinuxPharo-Kvm-Tests' );
			group: 'debugging' with: #( 'LinuxPharo-Debugging' );
			group: 'hypervisor' with: #( 'LinuxPharo-Hypervisor' );
			group: 'docker' with: #( 'LinuxPharo-Docker' );
			group: 'network' with: #( 'LinuxPharo-Network' );
			group: 'lab' with: #( 'LinuxPharo-Network' 'Gns3Pharo' );
			group: 'kernel-tests' with: #( 'LinuxPharo-Kernel-Tests' );
			group: 'gns3' with: #( 'LinuxPharo-GNS3' 'Gns3Pharo' );
			group: 'tests' with: #( 'LinuxPharo-Kernel-Tests' 'LinuxPharo-Debugging-Tests' 'LinuxPharo-Hypervisor-Tests' 'LinuxPharo-Docker-Tests' 'LinuxPharo-GNS3-Tests' ) ]
]

{ #category : 'accessing' }
BaselineOfLinuxPharo >> gns3Repository [

	^ self packagesAt: 'GNS3_PHARO_PACKAGES' or: 'github://linux-pharo/gns3-pharo:main/src'
]

{ #category : 'accessing' }
BaselineOfLinuxPharo >> mininetRepository [

	^ self packagesAt: 'MININET_PHARO_PACKAGES' or: 'github://linux-pharo/mininet-pharo:main/src'
]

{ #category : 'accessing' }
BaselineOfLinuxPharo >> packagesAt: aVariable or: aRepository [
	"The directory that the environment variable names, or aRepository. The minimal image has no
	OSEnvironment; it does not load these projects either."

	| directory |
	directory := Smalltalk at: #OSEnvironment ifPresent: [ :environment |
		             environment current at: aVariable ifAbsent: [ nil ] ].
	^ directory ifNil: [ aRepository ] ifNotNil: [ 'tonel://' , directory ]
]
