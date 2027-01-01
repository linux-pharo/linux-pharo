Extension { #name : 'Context' }

{ #category : '*LinuxPharo-Debugging' }
Context >> xray [
	"How the VM holds this context: bit 2 or 3 is set when its frame, or the place it goes
	on from, is in machine code. 0 when the VM has no such primitive."

	<primitive: 213>
	^ 0
]
