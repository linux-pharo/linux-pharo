"Save the image twice while the small kernel runs in it, and go on after each opening.
check.sh opens the image again whenever it was saved and closed; this script continues
where it stopped, because the process that runs it is saved with everything else.

First while the kernel idles between timer ticks, then while it computes. In the second
case the image is saved by a process above the tasks, so a task is saved in the middle
of a loop."
| note failed machine code slept switchesWhenSaved |
note := [ :text | Stdio stdout nextPutAll: 'save-resume: '; nextPutAll: text; lf; flush ].
failed := false.

"300 ticks of 10 ms: three seconds."
machine := LPSmallKernelMachine flagInImage new.
machine start: 'scenario_sleepers' withArguments: #( 10000000 300 2 ).
(Delay forMilliseconds: 1000) wait.
note value: 'saving while the kernel sleeps between ticks'.
Smalltalk snapshot: true andQuit: true.
note value: 'opened again'.
code := machine wait.
slept := (machine result: 7) // 1000.
note value: 'the sleepers finished with ' , code printString , ' after ' , (machine result: 2) printString
	, ' ticks; the kernel''s clock counted ' , slept printString , ' ms'.
(code = 0 and: [ (machine result: 2) >= 300 and: [ (machine result: 6) = 2 ] ]) ifFalse: [
	failed := true.
	note value: 'FAILED: the sleepers did not finish as they should' ].
"The time the image was closed is not on the kernel's clock: three seconds of ticks, not those plus the pause."
(slept between: 3000 and: 4500) ifFalse: [
	failed := true.
	note value: 'FAILED: the kernel''s clock should have counted about 3000 ms' ].

machine := LPSmallKernelMachine flagInImage new.
[
(Delay forMilliseconds: 300) wait.
switchesWhenSaved := machine call: 'switches'.
Stdio stdout nextPutAll: 'save-resume: saving while the kernel computes, after '; print: switchesWhenSaved; nextPutAll: ' switches'; lf; flush.
Smalltalk snapshot: true andQuit: true ] forkAt: 70.
code := machine run: 'scenario_turns' withArguments: #( 3 400000 ).
note value: 'opened again; the turns finished with ' , code printString , ' after ' , (machine result: 0) printString , ' switches'.
(code = 0 and: [ (machine result: 0) = 1200003 and: [ switchesWhenSaved between: 1 and: 1200000 ] ]) ifFalse: [
	failed := true.
	note value: 'FAILED: the tasks did not take their turns as they should' ].

note value: (failed ifTrue: [ 'done, FAILED' ] ifFalse: [ 'done, passed' ]).
Smalltalk exit: (failed ifTrue: [ 1 ] ifFalse: [ 0 ])
!
