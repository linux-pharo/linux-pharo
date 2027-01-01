"Start two machines of one kernel, alpha with 10.0.0.1 and beta with 10.0.0.2, each on a
port of one switch, wait for the prompts of their shells and evaluate the script named by
LINUX_PHARO_SCRIPT. See pair.sh. The script finds in (Smalltalk at: #LPPair), a Dictionary:

	#switch             the VSSwitch
	#machines           'alpha' and 'beta' with their machines, LPNetworkHosts
	#type               a block: name, command. Types the command on that machine's console
	#wait               a block: name, seconds. Waits for that machine's prompt; answers
	                    what its console has shown since the last command was typed
	#run                both, one after the other: name, command, seconds

The exit status is the value of (Smalltalk at: #LPPairStatus ifAbsent: [ 0 ])."
| environment switch hosts |
environment := OSEnvironment current.
switch := VSSwitch new.
hosts := OrderedDictionary new.
Smalltalk at: #LPPair put: (Dictionary newFrom: {
			 (#switch -> switch).
			 (#machines -> hosts).
			 (#type -> [ :name :command | (hosts at: name) type: command ]).
			 (#wait -> [ :name :seconds | (hosts at: name) waitForPrompt: seconds ]).
			 (#run -> [ :name :command :seconds | (hosts at: name) run: command timeout: seconds ]) }).
[
[
#( 'alpha' 'beta' ) withIndexDo: [ :name :index |
	hosts at: name put: (LPNetworkHost
			 start: (Smalltalk at: #LPKernel)
			 name: name
			 number: index
			 initrd: (Smalltalk at: #LPInitrd)
			 mtu: (environment at: 'LINUX_PHARO_MTU') asInteger).
	switch connect: (hosts at: name) networkDevice named: name ].
hosts do: [ :each | each waitForPrompt: 120 ].
(environment at: 'LINUX_PHARO_SCRIPT') asFileReference fileIn ]
	on: Error
	do: [ :error |
		Stdio stdout nextPutAll: error description; lf; nextPutAll: error signalerContext stackTraceString; lf; flush.
		Smalltalk exit: 1 ].
Smalltalk exit: (Smalltalk at: #LPPairStatus ifAbsent: [ 0 ]) ] forkAt: 75.
Semaphore new wait
!
