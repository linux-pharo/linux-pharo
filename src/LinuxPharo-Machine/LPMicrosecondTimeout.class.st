"
I wait on a semaphore for at most a number of microseconds. The image's own timeouts count in milliseconds, which is too coarse for a kernel's timer.
"
Class {
	#name : 'LPMicrosecondTimeout',
	#superclass : 'DelayWaitTimeout',
	#instVars : [
		'microseconds'
	],
	#category : 'LinuxPharo-Machine',
	#package : 'LinuxPharo-Machine'
}

{ #category : 'private' }
LPMicrosecondTimeout >> setMicroseconds: aNumberOfMicroseconds forSemaphore: aSemaphore [

	microseconds := aNumberOfMicroseconds max: 0.
	self setDelay: microseconds + 999 // 1000 forSemaphore: aSemaphore
]

{ #category : 'private' }
LPMicrosecondTimeout >> timingPriorityScheduleTicker: aDelayTicker [
	"The ticker that counts in microseconds takes the exact time; any other gets the milliseconds, rounded up."

	| scheduled |
	scheduled := super timingPriorityScheduleTicker: aDelayTicker.
	(scheduled and: [ aDelayTicker isKindOf: DelayMicrosecondTicker ]) ifTrue: [
		resumptionTick := aDelayTicker nowTick + microseconds ].
	^ scheduled
]
