"
A node of gns3-pharo that is a guest of a hypervisor, with a machine that stands in for a kernel (LPStandInKernel). It is asked as NLCompute asks it.
"
Class {
	#name : 'LPGuestNodeTest',
	#superclass : 'TestCase',
	#instVars : [
		'hypervisor'
	],
	#category : 'LinuxPharo-GNS3-Tests',
	#package : 'LinuxPharo-GNS3-Tests'
}

{ #category : 'running' }
LPGuestNodeTest >> setUp [

	super setUp.
	hypervisor := LPHypervisor on: LPStandInKernel
]

{ #category : 'running' }
LPGuestNodeTest >> tearDown [

	hypervisor guests do: [ :each |
		each kill.
		each remove ].
	super tearDown
]

{ #category : 'private' }
LPGuestNodeTest >> node: aName [

	^ LPGuestNode
		  hypervisor: hypervisor
		  name: aName
		  properties: (Dictionary newFrom: { 'address' -> '10.0.0.7'. 'mac_address' -> '02:00:00:00:00:07' })
		  initrd: #[  ]
]

{ #category : 'private' }
LPGuestNodeTest >> shownBy: aNode after: aNumber until: aString [
	"What the console showed after aNumber, once it has aString"

	| shown |
	shown := ''.
	500 timesRepeat: [
		shown := (aNode consoleAfter: aNumber) second.
		(shown includesSubstring: aString) ifTrue: [ ^ shown ].
		10 milliSeconds wait ].
	^ self fail: 'Not shown: ' , aString
]

{ #category : 'tests' }
LPGuestNodeTest >> testAConsoleThatGoesOnAcrossStops [

	| node position |
	node := self node: 'one'.
	self deny: node isStarted.
	node type: 'echo lost' , String lf.
	node start.
	self assert: node isStarted.
	self shownBy: node after: 0 until: '# '.
	position := (node consoleAfter: 0) first.
	node type: 'echo hello' , String lf.
	self shownBy: node after: position until: 'hello'.
	node stop.
	self deny: node isStarted.
	node type: 'echo lost' , String lf.
	position := (node consoleAfter: 0) first.
	node start.
	self assert: ((self shownBy: node after: position until: '# ') includesSubstring: 'lost') not
]

{ #category : 'tests' }
LPGuestNodeTest >> testAddressesOfItsProperties [

	| node |
	node := self node: 'one'.
	self assert: node guest address equals: '10.0.0.7'.
	self assert: node guest hardwareAddress equals: #[ 2 0 0 0 0 7 ]
]

{ #category : 'tests' }
LPGuestNodeTest >> testTheCableIsThereBeforeTheMachine [

	| node cable device |
	node := self node: 'one'.
	cable := LPStandInSwitch new.
	node link: cable.
	node deliver: #[ 1 2 3 ].
	node start.
	device := node instVarNamed: 'device'.
	self assert: (device instVarNamed: 'link') identicalTo: cable.
	node link: nil.
	self assert: (device instVarNamed: 'link') isNil.
	node link: cable.
	node stop.
	self assert: (node instVarNamed: 'device') isNil
]

{ #category : 'tests' }
LPGuestNodeTest >> testNamesAndDeleting [

	| one two |
	one := self node: 'lab pc.1'.
	two := self node: 'lab pc.1'.
	self assert: one guest name equals: 'lab-pc.1'.
	self assert: two guest name equals: 'lab-pc.1-2'.
	two start.
	two stop.
	two wasDeleted.
	self assert: hypervisor guests size equals: 1
]
