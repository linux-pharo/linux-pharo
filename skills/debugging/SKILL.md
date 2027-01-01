---
name: debugging
description: Debug the Linux kernel that runs inside a Pharo image like an ordinary program. Use when it is slow, stands still, computes a wrong value or panics, and when you want to count, stop at, watch or replace a C function of the kernel while it runs.
---

# Debug the kernel like an ordinary program

Every C function of the kernel is a method of a Pharo class, its memory is an
object, and every task is a Pharo process. So a running kernel can be looked
at, stopped and changed from the image it runs in, without building it again
and without booting it again. This page is for people and for agents: find
the symptom, run the lines, compare with the output shown. Everything here
was run on 2027-01-01, except where it says "not tried".

## Which tool

| What you see | First | Then |
|---|---|---|
| It is slow | [Sample](#sample) the slow case and a fast one, and look at the difference | [Count](#count) the calls that differ |
| It stands still | [The open calls of every task](#what-every-task-does) | [Stop](#stop-and-look) at the function that should have run |
| A value is wrong | [Watch](#watch-memory) the address: who writes it? | Stop at that function |
| It panics or stops with an error | The console names the C functions that were open | Boot again and stop at the innermost of them |
| One program ends with "Segmentation fault" | The kernel's log has a line such as `fault[481]: segfault at 7ffffff0 in write_there`: the address, and the C function of the program | Look at that function in the program's source |
| Two machines do not reach each other | `printTableOn:` of their switch: the [counts](../../docs/design/network.md#what-the-switch-does-with-a-frame) of each rule and port say how far frames come | Count `eth_type_trans` (received) and `pharo_net_start_xmit` (sent); machines of one kernel are counted together |
| You have a guess | [Replace](#replace-a-function) the function while the kernel runs | Write the change in C |
| It looks like none of the kernel's business | [From both sides](#from-both-sides) | |

## Start

Run `./build.sh` once. It leaves the kernel in `work/build` and the programs
in `work/user/initramfs.cpio`. Then `tools/debug/debug.sh` boots this kernel
as `tools/boot/boot.sh` does, and evaluates a script of yours above the
kernel's tasks while it runs:

```sh
LLVM2PHARO=work/llvm2pharo PHARO_VM=work/vm/pharo INITRD=work/user/initramfs.cpio \
    tools/debug/debug.sh work/build script.st console=pharo
```

A script begins like this. The rest of this page is what comes after it.

```smalltalk
| machine probe |
machine := Smalltalk at: #LPMachineToDebug.
probe := LPKernelProbe on: machine.
(Delay forSeconds: 20) wait.	"or until (Smalltalk at: #LPConsoleText) contents shows something"
```

Print with `nextPutAll: x printString`: `Stdio stdout` does not understand all
that `print:` sends for a collection.

Booting takes a second or two. Translating the kernel before it takes 40
seconds to a minute on a quiet machine. When your script ends, the kernel
ends too.

The examples below are about TCP, and the kernel of `build.sh` has no
network. They need the kernel and the programs that
[experiments/network/run.sh](../../experiments/network/run.sh) builds: `build`
and `speed.cpio` in its work directory. The complete script is
[experiments/network/debug.st](../../experiments/network/debug.st); its first
lines say what to put on the command line.

## One example from beginning to end

**The question.** On aarch64, TCP between two processes inside the machine
carried 15 MB/s, and within one process 40. On x86-64 both carried 40.
AF_UNIX sockets and pipes showed no such difference.

**Two samples.** The slow profile was flat: no function stood out, and
functions of the scheduler, the timer and the splitting of packets had moved
up. That suggested too many task switches, packets cut too small, or
checksums. Each can be counted.

**The counts.** All three were wrong. The slow case slept less often, its
segments were larger, and no checksum of data was computed. For each read the
kernel did the same work as in the fast case; every step of it took longer.
So the kernel was not the place to look.

| aarch64, 64 KB at a time | 1.25 MB for machine code | 8 MB |
|---|---|---|
| Within one process | 107 MB/s | 162 MB/s |
| Between two processes | 22 MB/s | 155 MB/s |
| The reader slept, in 3 s | 159 times | 5,936 times |
| Bytes in a segment | 50,395 | 34,526 |
| The VM threw machine code away, in 8 s | 1,815 times | once |

**The cause.** The JIT keeps machine code in a place of fixed size. What TCP
needs with two processes did not fit into 1.25 MB on aarch64, so the VM kept
throwing away code it needed again a moment later. Nothing else was changed
between the two columns. x86-64 was just below that edge, and a later
translator took it over: 61 MB/s and 128 MB/s. The scripts ask for 16 MB now
(`CODE_SIZE` changes it).

**What the flat profile meant.** When every function is a little slow, look
below the functions.

## Sample

```smalltalk
| sampler |
sampler := LPKernelSampler on: machine.
sampler start.
(Delay forSeconds: 5) wait.
sampler stop.
sampler reportOn: Stdio stdout.
```

```
317 samples, 94% in machine code; the VM made room for machine code 0 times
innermost
  6.6% page_ref_inc
  4.7% __skb_datagram_iter
  4.7% pharo_host_irq_save
open
  99.1% pharo_host_enter_user
  64.4% program: write
```

- Read the first line first. If the VM made room many times a second, or few
  samples are in machine code, stop here: that is the cause or hides it.
- One profile says little. Take one of a case that is fast.
- Traps: the VM changes processes only at calls and at the end of a loop's
  round, so a long primitive is counted for what runs after it. On a busy
  host there are far fewer than 200 samples a second.

## Count

```smalltalk
probe count: #( 'tcp_recvmsg' 'schedule' 'tcp_gso_segment' '__skb_checksum_complete' ).
(Delay forSeconds: 10) wait.
Stdio stdout nextPutAll: probe counts printString; lf.
```

In the example, 10 seconds gave 8,908 calls of `tcp_recvmsg`, 15,309 of
`schedule`, 788 of `tcp_gso_segment` and none of `__skb_checksum_complete`.

- Exact, where a sampler guesses. To do something else at each call, give
  `at: 'schedule' do: [ :arguments | ... ]` a block.
- Divide by something the two cases share, such as calls of `tcp_recvmsg`.
- Traps: a function has one probe; a new one replaces it. A function that
  clang inlined is not there, and the probe says so; `static` functions often
  are not. Look for a name with `machine class selectorsByName keys`.

## Stop, and look

```smalltalk
probe stopAt: 'tcp_gso_segment'.
(probe waitForStop: 60 seconds) ifTrue: [
	Stdio stdout nextPutAll: probe arguments printString; lf; nextPutAll: probe stack printString; lf.
	Stdio stdout nextPutAll: (probe uint32At: probe arguments first + 68) printString; lf.
	probe proceed ].
```

```
tcp_gso_segment(0x5B5CB0, 0x52000004C69)
tcp_gso_segment < tcp4_gso_segment < inet_gso_segment < skb_mac_gso_segment < __skb_gso_segment < validate_xmit_skb < ...
65536
```

This answered why packets are split at all, on a device that says it does
not need it. The features in the second argument have no TCP segmentation
in them, and 68 is the place of `len` in this kernel's `sk_buff`: the kernel
takes the feature away from a packet of 65,536 bytes or more with its
headers.

- The kernel stands still as long as you like and goes on with `proceed`; an
  open TCP connection survived it. `stopAt:when:` takes a condition on the
  arguments.
- Traps: it stops once; ask again for the next time. Clocks go on, so the
  kernel sees the pause as time that passed. The kernel has no debug
  information: find the place of a field with `offsetof` in a file compiled
  with the kernel's flags, or by looking for a value you know.

## What every task does

While the kernel stands at a stop, or when it hangs:

```smalltalk
((machine instVarNamed: 'tasks') select: [ :task | task notNil ]) do: [ :task |
	task process suspendedContext ifNotNil: [ :context |
		Stdio stdout nextPutAll: task printString; nextPutAll: ': '; nextPutAll: (machine cStackFrom: context) printString; lf ] ]
```

```
task 1: pharo_host_task_switch < __switch_to < __schedule < schedule < schedule_timeout
task 13: pharo_host_task_switch < __switch_to < __schedule < schedule < kswapd
task 16: tcp_gso_segment < tcp4_gso_segment < inet_gso_segment < ...
```

## Watch memory

```smalltalk
| watched |
watched := probe watchFrom: address to: address + 1024.
(Delay forSeconds: 2) wait.
watched remove.
watched writes do: [ :each | Stdio stdout nextPutAll: each printString; lf ]
```

Each write comes with the C functions that were open. For the first 1,024
bytes of a socket, two seconds gave 1,655 writes: most often
`tcp_sendmsg_locked` at byte 220 and `__sk_mem_schedule` at byte 200.

- No limit on the size of the range, unlike the debug registers of a CPU.
- The addresses are the kernel's. A program's memory is another `ByteArray`:
  `(machine instVarNamed: 'user') uint32AtOffset: address` reads that of the
  process that runs, `(machine userMemories at: handle) bytes` that of any.
  Its writes cannot be watched.
- Traps: reads are not noted. The kernel is slower while you watch, as every
  access becomes two. A call that is open may have taken hold of the memory
  before you began.

## Replace a function

```smalltalk
probe replace: 'validate_xmit_skb' with: [ :skb :dev | skb ].
"..."
probe remove: 'validate_xmit_skb'.
```

The replacement takes the arguments of the C function and answers what it
would answer. This one lets every packet through unsplit. It went in and out
while a connection was busy, with no new boot and no new connection: calls of
`tcp_gso_segment` in 10 seconds went from 138 to 0, and with the original
back to 15.

Exactly what happens:

- The **next** call finds the new function, also from loops that are running
  and through function pointers.
- A call that is **already open** goes on in the old code to its end. A
  function that never returns, such as the loop of a kernel thread, is not
  replaced.
- A function that was inlined into its caller stays in the caller.
- All machines of the same class in the image are changed together.
- The replacement is written in Smalltalk, not in C. Loading one function
  compiled from C into a running kernel: not tried.

## From both sides

The image shows the kernel's functions and values. Under them is the VM, an
ordinary C program, and `gdb` shows that one at the same time. Together they
tell whose mistake it is:

| Ask | If so | Look at |
|---|---|---|
| Does the same C code do it on an ordinary Linux? | The kernel or your program | This page |
| Does the C function give another answer compiled for the host? | The translation | `checks/kernel-lib` |
| Do the same methods behave differently with another VM, or another `--codeSize`? | The VM | `gdb` |

In the example, `gdb` confirmed the cause from below. It counts calls in
the VM without stopping there, if told to ignore them:

```sh
gdb -nx -ex 'set breakpoint pending on' -ex 'handle SIGINT stop nopass' \
    -ex 'break cogselector' -ex 'ignore 1 2000000000' \
    -ex 'break compactCogCompiledCode' -ex 'ignore 2 2000000000' \
    -ex run --args path/to/lib/pharo --codeSize=1280k --headless ...
```

Press Ctrl-C, `info breakpoints`, `continue`, and again after ten seconds.
`cogselector` makes machine code for one method; `compactCogCompiledCode`
makes room.

| In about 12 s of TCP between two processes | 1.25 MB | 8 MB |
|---|---|---|
| `cogselector` | 13,509 | 7,961 |
| `compactCogCompiledCode` | 107 | 0 |

- Traps: `gdb` needs the VM's executable, not the shell script `pharo`.
  Attaching to a VM that runs already may be forbidden
  (`kernel.yama.ptrace_scope`); starting it from `gdb` is not. Both counts
  were taken on a busy machine, and not all code was compiled yet with 8 MB.

Tools inside the Linux that runs here:

| Tool | Now |
|---|---|
| `/proc`, `/sys` | Work ([kernel-features.md](../../docs/design/kernel-features.md)) |
| `TCP_INFO`, `getrusage()` | Work; [speed.c](../../experiments/network/speed.c) uses both |
| Dynamic debug | Can be configured; using it was not tried |
| Socket filters, `tcpdump` | The translator does not know an instruction of the BPF interpreter; they would stop the kernel (reasoning) |
| `strace`, `ftrace`, `perf`, `bpftrace` | Not tried |

## Compared with other ways

| | Here | [User Mode Linux](https://www.kernel.org/doc/html/latest/virt/uml/user_mode_linux_howto_v2.html) with gdb | [gdb](https://www.kernel.org/doc/html/latest/process/debugging/gdb-kernel-debugging.html) and QEMU | ftrace, [bpftrace](https://github.com/bpftrace/bpftrace) |
|---|---|---|---|---|
| Stop, open calls, values | Yes; fields by their offset | Yes, with types and lines of source | Yes, with types and lines of source | Open calls and values, without stopping |
| Count calls | Yes | With breakpoints | With breakpoints, slow | Yes, and fast |
| Watch memory | Any range | A few words | A few words | No |
| Replace a function that runs | One line | No such command | No such command | No; [livepatch](https://www.kernel.org/doc/html/latest/livepatch/livepatch.html) does, with a module |
| Real hardware, several CPUs | No | No hardware | Emulated, several CPUs | Yes |
| Speed | Slow: a compiler takes 10 to 11 times as long as native code ([performance](../../docs/design/performance.md#real-programs)) | Near native for computing | Near native with KVM | Native |

What this cannot do: drivers of real hardware, races between CPUs (there is
one), anything that depends on real speed, and mistakes of the compiler for
a real architecture. The columns about other tools are from their
documentation and from experience with them, not from measurements here.

## To come: the same run again

A mistake that shows once in a hundred runs is easiest to find when that run
can be repeated. The idea is old:
[ReVirt](https://www.usenix.org/legacy/event/osdi02/tech/dunlap.html) (2002)
logs what comes into a virtual machine and runs it again, QEMU has
[record and replay](https://www.qemu.org/docs/master/system/replay.html), and
[rr](https://github.com/rr-debugger/rr) does it for programs. A kernel with
one CPU, whose input all passes through a few functions of the image, suits
it: log what came in and when, and give it in again at the same places, with
probes this time. That is not in this repository yet.

## Keep this page true

Use it whenever you look into the kernel. When a line here does not work, or
you needed something it lacks, change it in the same commit. The tools are
`src/LinuxPharo-Debugging` (`LPKernelProbe`, `LPWatchedMemory`,
`LPKernelSampler`) with tests in `src/LinuxPharo-Debugging-Tests`, which
`tools/debug/test.st` runs.
