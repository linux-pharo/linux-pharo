"
A request of the guest ends with the error of this number (errno).
"
Class {
	#name : 'LPFileServerError',
	#superclass : 'Error',
	#instVars : [
		'number'
	],
	#category : 'LinuxPharo-Files',
	#package : 'LinuxPharo-Files'
}

{ #category : 'accessing' }
LPFileServerError >> number [

	^ number
]

{ #category : 'accessing' }
LPFileServerError >> number: anInteger [

	number := anInteger
]
