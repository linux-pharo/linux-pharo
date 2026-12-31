"Measure what the machine costs with the small kernel: a task switch, enabling and
disabling interrupts, delivering one, reading the clock, arming the timer, how late the
timer comes and how much CPU an idle machine uses. Prints one line per number.
See measure.sh."
| out line nsPer percentiles cpu run machineFor bench empty microsecondsToRun |
out := Stdio stdout.
microsecondsToRun := [ :block |
                     | started |
                     started := Time microsecondClockValue.
                     block value.
                     Time microsecondClockValue - started ].
line := [ :name :value | out nextPutAll: name; nextPutAll: ': '; nextPutAll: value asString; lf; flush ].
cpu := [
       | fields |
       fields := ('/proc/self/stat' asFileReference readStreamDo: [ :stream | stream upToEnd ]) substrings.
       ((fields at: 14) asInteger + (fields at: 15) asInteger) * 10 ].
machineFor := [ :variant | (LPSmallKernelMachine perform: variant) new ].
"Nanoseconds for one of count things, each done inside the function that the machine runs."
bench := [ :variant :function :count |
         | machine microseconds |
         machine := machineFor value: variant.
         microseconds := microsecondsToRun value: [ machine run: function withArguments: { count } ].
         microseconds * 1000 / count ].
nsPer := [ :number | (number printShowingDecimalPlaces: 1) , ' ns' ].
percentiles := [ :numbers :unit |
               | sorted at |
               sorted := numbers asSortedCollection asArray.
               at := [ :share | sorted at: ((sorted size * share) ceiling max: 1) ].
               sorted isEmpty
	               ifTrue: [ 'no samples' ]
	               ifFalse: [
		               sorted size printString , ' samples; min ' , sorted first printString , ', median ' , (at value: 0.5) printString
		               , ', 90% ' , (at value: 0.9) printString , ', 99% ' , (at value: 0.99) printString , ', max '
		               , sorted last printString , ' ' , unit ] ].

line value: 'VM' value: Smalltalk vm version lines first , ', heartbeat every ' , (Smalltalk vm parameterAt: 26) printString , ' ms'.

"Task switches"
line value: 'one task switch, through schedule() of the small kernel' value: (nsPer value: (bench value: #flagInImage value: 'bench_switch' value: 1000000)).
[
| a b done count microseconds |
a := Semaphore new.
b := Semaphore new.
done := Semaphore new.
count := 500000.
microseconds := microsecondsToRun value: [
	                [ count timesRepeat: [ a wait. b signal ] ] forkAt: 65.
	                [ count timesRepeat: [ a signal. b wait ]. done signal ] forkAt: 65.
	                done wait ].
line value: 'one switch between two processes through semaphores, nothing else' value: (nsPer value: microseconds * 1000 / (count * 2)) ] value.

"The flag that enables interrupts"
#( #flagInImage #flagInMemory ) do: [ :variant |
	empty := bench value: variant value: 'bench_empty' value: 20000000.
	line value: variant , ': the empty loop, one round' value: (nsPer value: empty).
	line
		value: variant , ': save and restore the flag while disabled'
		value: (nsPer value: (bench value: variant value: 'bench_irq_flags' value: 20000000) - empty).
	line
		value: variant , ': save and restore the flag while enabled (looks for pending interrupts)'
		value: (nsPer value: (bench value: variant value: 'bench_irq_enabled' value: 20000000) - empty).
	line
		value: variant , ': disable, raise, enable, run an empty handler'
		value: (nsPer value: (bench value: variant value: 'bench_irq_deliver' value: 2000000)) ].

"Time"
line value: 'read the clock' value: (nsPer value: (bench value: #flagInImage value: 'bench_clock' value: 5000000)).
line value: 'arm the timer for later than it is armed for' value: (nsPer value: (bench value: #flagInImage value: 'bench_timer_arm' value: 5000000)).

"How late the timer interrupt is: from the deadline the kernel asked for to its handler
(nanoseconds, by the kernel's clock), and from the clock process raising it to the
handler (microseconds, by the host's)."
run := [ :name :preemptive :function :arguments |
       | machine code |
       machine := machineFor value: #flagInImage.
       machine preemptive: preemptive.
       machine recordInterruptLatencies.
       code := machine run: function withArguments: arguments.
       line value: name , ', halted with' value: code printString.
       line value: name , ', deadline to handler' value: (percentiles value: machine samples value: 'ns').
       line value: name , ', raised to handler' value: (percentiles value: machine interruptLatencies value: 'us') ].
run value: 'timer every 1 ms, idle kernel' value: false value: 'scenario_sleepers' value: #( 1000000 3000 1 ).
run value: 'timer every 1 ms, kernel in a loop that enables interrupts each round' value: false value: 'scenario_busy' value: #( 1000000 3000 1 ).
run value: 'timer every 1 ms, kernel in a loop that only jumps back, preemptive' value: true value: 'scenario_busy' value: #( 1000000 3000 0 ).
run value: 'timer every 100 us, idle kernel' value: false value: 'scenario_sleepers' value: #( 100000 5000 1 ).

"CPU time of an idle machine"
[
| before wall |
before := cpu value.
(Delay forSeconds: 5) wait.
line value: 'CPU used in 5 s by the image alone' value: (cpu value - before) printString , ' ms'.
"Without any machine: what one wakeup by the image's own Delay costs."
before := cpu value.
wall := Time millisecondsToRun: [ 500 timesRepeat: [ (Delay forMilliseconds: 10) wait ] ].
line value: 'CPU used by the image alone waiting 10 ms, 500 times' value: (cpu value - before) printString , ' ms in ' , wall printString , ' ms'.
#( #( 100000000 50 ) #( 10000000 500 ) #( 1000000 5000 ) ) do: [ :each |
	| machine |
	machine := machineFor value: #flagInImage.
	before := cpu value.
	wall := Time millisecondsToRun: [ machine run: 'scenario_sleepers' withArguments: { each first. each second. 3 } ].
	line
		value: 'CPU used by three tasks that wake every ' , (each first // 1000) printString , ' us, ' , each second printString , ' times'
		value: (cpu value - before) printString , ' ms in ' , wall printString , ' ms; idled ' , (machine result: 1) printString , ' times' ] ] value.

Smalltalk exit: 0
!
