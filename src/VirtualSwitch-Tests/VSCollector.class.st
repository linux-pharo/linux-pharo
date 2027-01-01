"
I am a device for tests: I keep the frames that come out of a switch, and send what I am told to.
"
Class {
	#name : 'VSCollector',
	#superclass : 'Object',
	#instVars : [
		'link',
		'frames',
		'arrived'
	],
	#category : 'VirtualSwitch-Tests',
	#package : 'VirtualSwitch-Tests'
}

{ #category : 'link' }
VSCollector >> deliver: aFrame [

	frames add: aFrame.
	arrived signal
]

{ #category : 'accessing' }
VSCollector >> frames [

	^ frames
]

{ #category : 'initialization' }
VSCollector >> initialize [

	super initialize.
	frames := OrderedCollection new.
	arrived := Semaphore new
]

{ #category : 'link' }
VSCollector >> link: aPort [

	link := aPort
]

{ #category : 'sending' }
VSCollector >> send: aFrame [

	link receive: aFrame
]

{ #category : 'accessing' }
VSCollector >> waitForFrame [
	"Answer whether one came within two seconds."

	^ (arrived waitTimeoutSeconds: 2) not
]
