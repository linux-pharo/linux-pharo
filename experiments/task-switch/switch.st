"Three ways to hand control from one kernel task to another, timed: each task is a
process and waits on a semaphore (what LPMachine does); each is a process and the
switch is resume and suspend; all tasks share one process and the switch swaps the
chain of contexts. Prints nanoseconds per switch. Needs only a Pharo image:

	pharo --headless Pharo.image st experiments/task-switch/switch.st"
| line count time class a b done first second coroutine |
line := [ :name :microseconds :switches |
        Stdio stdout
	        nextPutAll: name; nextPutAll: ': ';
	        nextPutAll: (microseconds * 1000 / switches printShowingDecimalPlaces: 1); nextPutAll: ' ns per switch'; lf; flush ].
time := [ :block |
        | started |
        started := Time microsecondClockValue.
        block value.
        Time microsecondClockValue - started ].
count := 1000000.

a := Semaphore new.
b := Semaphore new.
done := Semaphore new.
line value: 'two processes, semaphores' value: (time value: [
		 [ count timesRepeat: [ a wait. b signal ] ] forkAt: 65.
		 [ count timesRepeat: [ a signal. b wait ]. done signal ] forkAt: 65.
		 done wait ]) value: count * 2.

"resume puts the other process on the run queue; suspend takes this one off. Without a
semaphore a resume that comes before the suspend is lost, so the second process must be
suspended before the first resumes it: it starts suspended, and each suspends itself
right after resuming the other, at one priority, where nothing runs in between."
done := Semaphore new.
second := [ [ first resume. Processor activeProcess suspend ] repeat ] newProcess.
second priority: 65.
first := [ count timesRepeat: [ second resume. Processor activeProcess suspend ]. done signal ] newProcess.
first priority: 65.
line value: 'two processes, resume and suspend' value: (time value: [ first resume. done wait ]) value: count * 2.
second terminate.

"One process. The method swaps the sender of its own context for the saved chain of
the other task, so its return lands there."
class := Object newAnonymousSubclass.
class addInstVarNamed: 'other'.
class compile: 'other: aContext other := aContext'.
class compile: 'transfer other := thisContext swapSender: other'.
class compile: 'run: count
	count timesRepeat: [ self transfer ]'.
class compile: 'serve
	[ self transfer ] repeat'.
coroutine := class new.
[
coroutine other: [ coroutine serve ] asContext.
line value: 'one process, swapping context chains' value: (time value: [ coroutine run: count ]) value: count * 2 ]
	on: Error
	do: [ :error | Stdio stdout nextPutAll: 'one process, swapping context chains: failed, ' , error description; lf; flush ].
Smalltalk exit: 0
!
