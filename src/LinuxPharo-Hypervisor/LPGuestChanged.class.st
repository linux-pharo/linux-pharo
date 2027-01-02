"
I am announced by a hypervisor when a guest of it changes: state is #created, #running, #exited or #removed.

	hypervisor announcer
		when: LPGuestChanged
		do: [ :change | Transcript showCr: change guest name , ' is ' , change state ]
		for: self

I am delivered in the process that made the change. For #exited that is a process above the guests, so a handler that takes long forks.
"
Class {
	#name : 'LPGuestChanged',
	#superclass : 'Announcement',
	#instVars : [
		'guest',
		'state'
	],
	#category : 'LinuxPharo-Hypervisor',
	#package : 'LinuxPharo-Hypervisor'
}

{ #category : 'instance creation' }
LPGuestChanged class >> guest: aGuest state: aSymbol [

	^ self new setGuest: aGuest state: aSymbol
]

{ #category : 'accessing' }
LPGuestChanged >> guest [

	^ guest
]

{ #category : 'initialization' }
LPGuestChanged >> setGuest: aGuest state: aSymbol [

	guest := aGuest.
	state := aSymbol
]

{ #category : 'accessing' }
LPGuestChanged >> state [

	^ state
]
