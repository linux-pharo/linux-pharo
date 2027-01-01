# checks/small-kernel

Checks the machine a kernel runs on, before there is a Linux to run on it.

`arch/pharo` asks the Pharo image for a few things: create a task and switch
to it, disable and enable interrupts, read the clock, arm a timer, idle, stop.
The Pharo side of that is the class `LPMachine`
([src/LinuxPharo-Machine](../../src/LinuxPharo-Machine)). This directory holds
a kernel of 230 lines that asks for the same things in the same way, and tests
that run it.

```sh
LLVM2PHARO=/path/to/llvm2pharo checks/small-kernel/check.sh     # about 20 s
LLVM2PHARO=/path/to/llvm2pharo checks/small-kernel/measure.sh   # about a minute, on a quiet machine
checks/small-kernel/fresh-box.sh /path/to/llvm2pharo            # on a machine that has no Pharo yet
```

Everything here is MIT. Nothing is taken from Linux: the small kernel is
written for this purpose, and it stays useful as the place where a change to
the machine is tried before the real kernel sees it.

## Files

| File | |
|---|---|
| `host.h` | What a kernel may ask of the image, and what each function promises. `arch/pharo` declares the same functions in a header of its own |
| `small-kernel.h`, `small-kernel.c` | The kernel: tasks that take turns in slot order, sleeping and waking, an interrupt table, a periodic timer on the one-shot timer of the host, an idle loop that halts when no task is left |
| `scenarios.c` | What the tests run on it. Each `scenario_*` function is an entry point that ends in a halt; the halt code is the number of things that went wrong |
| `compile.sh` | clang to bitcode, for the triple the kernel uses |
| `check.sh` | Compile, translate, run the SUnit tests (`LPMachineTest`), then save the image while the kernel runs and go on after opening it again |
| `measure.sh` | The numbers in [measurements](../../docs/measurements.md#the-machine-under-the-small-kernel) |

## What is checked

| | How |
|---|---|
| Tasks switch in the order the kernel decided | Two, three and five tasks take turns; each checks that it runs when it should and that its own values are still on its C stack. 10,000 switches, and 1,200,000 in the saved image |
| A task that ends is released | 500 tasks are created, run and exit in 15 slots; afterwards the image has no more processes than before |
| A new task starts in its entry function, on its own stack | Every scenario with tasks |
| Interrupts are not delivered while disabled | Raised by the kernel itself, and by the timer during a 20 ms loop with interrupts disabled |
| They are delivered the moment they are enabled, lowest number first, with interrupts disabled in the handler | The same scenario; nested disabling included |
| None is lost | 1,000 rounds of disable, raise, enable: 1,000 handler calls. Raising one that is pending already changes nothing, as on a real interrupt line |
| An interrupt wakes a task, and the kernel switches to it on the way out | A task that computes and never yields is interrupted by the timer five times; the sleeper runs in between |
| The two ways to deliver | With `preemptive: true` the timer gets through to a loop that only jumps backwards; with the default it does not, and does when the loop passes a point where interrupts are enabled |
| The same with the flag in the kernel's memory | `small-kernel-memflag.bc`, compiled with `-DIRQ_FLAG_IN_MEMORY` |
| The timer is never early, no tick is missing | 250 ticks of 2 ms |
| The clock starts near zero and never goes back | |
| An idle machine uses no CPU | Three tasks wake every 100 ms for two seconds; the CPU time of the thread that runs the image, from `/proc/thread-self/stat`, stays under a tenth of the time that passed |
| Halt, return, panic, restart, an error in a task | Each reaches whoever started the machine: a code, `nil`, or an `LPMachineError` from which the C calls of the failed task can still be walked |
| The image's own processes do not disturb | Busy processes at the priorities of the user interface, finalization and input get no time at all while the kernel computes, and run while it idles |
| Dropping a task's C calls (for `exec`) | `unwindTaskAndDo:` from 20 calls deep |
| An interrupt reaches a task that runs user code | A loop that never enters the kernel: each tick is brought into it by a call put on top of the task's process, and the other task runs only when that call switches to it. The same with a megabyte copied in one primitive in every round, with a wait in the image in every round, and after a wait of 30 ms that did not say it left user code: no wait ends early |
| `memcpy`, `memmove`, `memset` answered by the machine | Without the small kernel (`LPMemoryFunctionsTest`): against the loops of the C functions, moves by every distance from 20 down to 20 up, a length of 0 at any address, and ranges that end outside of the memory, which are errors before anything is written |
| User programs in an image without the translator | Without the small kernel (`LPProgramLoaderTest`): bitcode is answered as no program, a damaged file too, and no method of `src/` names a class of the translator |
| Saving the image | Saved and closed twice while the kernel runs: once while it sleeps between ticks, once in the middle of a loop, by a process above the tasks. Opened again, it goes on; the three seconds the image stayed closed are not on the kernel's clock |

It needs what llvm2pharo needs (a Pharo VM, the Pharo 15 image, libLLVM),
and clang with `llvm-link`.

The [small-kernel workflow](../../.github/workflows/small-kernel.yml) runs
`fresh-box.sh` on x86_64 and arm64 whenever the machine, its tests or this
directory change.
