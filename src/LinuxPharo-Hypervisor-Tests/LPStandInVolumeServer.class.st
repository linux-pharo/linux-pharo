"
I stand in for a server of files, for LPGuestVolume: I hear whether I am mounted, and can say that I could not be.
"
Class {
	#name : 'LPStandInVolumeServer',
	#superclass : 'Object',
	#instVars : [
		'failure',
		'heard',
		'closed'
	],
	#category : 'LinuxPharo-Hypervisor-Tests',
	#package : 'LinuxPharo-Hypervisor-Tests'
}

{ #category : 'running' }
LPStandInVolumeServer >> client: aGuestProcess [

]

{ #category : 'running' }
LPStandInVolumeServer >> close [

	closed := true.
	heard signal
]

{ #category : 'accessing' }
LPStandInVolumeServer >> failure: aStringOrNil [

	failure := aStringOrNil
]

{ #category : 'initialization' }
LPStandInVolumeServer >> initialize [

	super initialize.
	heard := Semaphore new.
	closed := false
]

{ #category : 'testing' }
LPStandInVolumeServer >> isClosed [

	^ closed
]

{ #category : 'running' }
LPStandInVolumeServer >> nextPutAll: aString from: aSymbol [

	heard signal
]

{ #category : 'running' }
LPStandInVolumeServer >> waitMounted [

	heard wait.
	^ failure
]
