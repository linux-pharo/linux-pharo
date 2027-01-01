# experiments/fork-copy

Tries `fork` on a machine without an MMU before the kernel has it:
[decision 0018](../../docs/decisions/0018-fork-without-an-mmu.md), option 3,
"copy at fork, exchange at the switch". The question it answers is the one
every option of that decision depends on: can a chain of contexts be copied
in the middle of calls, so that the parent and the child both return through
it?

It can. The numbers are in
[measurements](../../docs/measurements.md#fork-on-a-stand-in-for-the-kernel).

It then tried a second form of the memory beside the first, `FORK_FORM=own`:
every process has a `ByteArray` to itself, a fork copies it, and nothing is
exchanged. That form was chosen
([decision 0025](../../docs/decisions/0025-a-memory-of-its-own-for-every-process.md))
and is what the kernel has now; its numbers are in
[measurements](../../docs/measurements.md#a-memory-of-its-own-for-every-process).

```sh
LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh check     # 14 cases against expected.txt
LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh broken    # what a copy of the contexts alone gets wrong
LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh jit       # which methods of a copied chain had machine code
LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh measure   # the numbers, on a quiet machine
LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh uaccess   # what the kernel pays to read and write user memory
FORK_FORM=own LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh check     # the 14 cases with a memory per process
FORK_FORM=own FORK_REUSE=1 LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh measure
experiments/fork-copy/fresh-box.sh /path/to/llvm2pharo check          # on a machine that has no Pharo yet
```

It needs what llvm2pharo needs (a Pharo VM, the Pharo 15 image, libLLVM) and
clang. Everything here is MIT.

## What it is

There is no Linux in it. `fork.c` is a program without a C library, compiled
and translated like any user program
([user-space.md](../../docs/design/user-space.md)). It runs on `LPForkKernel`,
which is the stand-in kernel of [tools/user](../../tools/user) with more than
one process: `clone`, `wait4`, `sched_yield`, one Pharo process per task.
What the real kernel and the image would do between them for a `fork`, it
does in Smalltalk:

- **The chain.** `LPChainCopier` copies the contexts from the program's
  system call method down to its start method, and the program's instance.
  The child's process continues the copy, with 0 as the result of the system
  call.
- **The memory.** Parent and child claim the same addresses. The contents
  are copied once at `fork`. Whoever is not running has its contents in a
  save area; switching to it exchanges the range with its save area. When the
  one in place has ended, the other is copied back and nothing is exchanged
  any more.
- **The memory, with `FORK_FORM=own`.** Every process has a `ByteArray` to
  itself, as large as the process. A fork copies the parent's into one for
  the child's instance; a switch changes which memory the stand-in reads and
  writes for system calls, and copies nothing. With `FORK_REUSE=1` the memory
  of a process that ended is the next child's, so that a fork allocates
  nothing.

## Files

| File | |
|---|---|
| `fork.c` | The program: eight scenarios, each printing lines that start with `parent:` or `child:` |
| `src/LinuxPharo-ForkExperiment` | `LPForkKernel` (tasks, `fork`, the exchange, a memory per process), `LPForkProgram` (Smalltalk code that the C program calls to put an `ensure:`, an `on:do:`, a block or a `setjmp` between its frames), `LPUserDoor` (the calls a kernel would make for user memory that is not its own). The copy of a chain, `LPChainCopier`, is in [src/LinuxPharo-User](../../src/LinuxPharo-User) now: the kernel's `fork` uses it |
| `case.st` | Runs one case and prints what the kernel counted |
| `memory.st` | Times copies inside the memory |
| `uaccess.st` | Times a word, a block and a string between the kernel and a program, in one memory and with the program's memory apart |
| `spawn-cost.c` | For the real kernel, not the stand-in: what `vfork`, `posix_spawn` and `fork` cost a program of a given size, and what it costs to grow |
| `run.sh`, `fresh-box.sh`, `load.st` | Build an image with everything loaded, run the cases |
| `expected.txt`, `expected-own.txt` | What `run.sh check` has to print, without the lines that start with `note:` or `time:`; the second with `FORK_FORM=own` |

## What is checked

Every case runs twice before the run that counts, so that the JIT has
compiled the methods; `run.sh jit` shows which methods of the copied chain
had machine code.
It asks primitive 216 through `tryPrimitive:withArgs:`, after the run and
about those few methods. Asked that way about every method, the VM stops
once the code zone has been compacted during the call, which primitive 118
is not prepared for; a method that has `<primitive: 216>` itself can be
asked about any number of methods (`experiments/memory-access/jit-refusals.st`
does that).

| Case | What both sides have to get right |
|---|---|
| `chain 10 1`, `chain 100 3`, `chain 1000 3` | `fork` 11, 101 and 1,001 calls deep. Each frame has a value in a temporary of the method and a variable in memory. The child writes to the variable of every frame; both return through all frames, checking both values and the sum the calls return. With `3`, parent and child take turns at every return: 2,002 exchanges at depth 1,000 |
| `chain 10 3`, parent first | The same when the parent goes on after `fork` |
| `chain 10 4` | `vfork`: the child returns through the frames and calls a function. **The parent then finds the variable of all 11 frames overwritten.** A child of `vfork` must not return from the function that called it, here as on every Linux |
| `unwind` | An `ensure:` and an `on:do:` between the frames. Both sides return through the `ensure:`, and both leave through it by an exception; its block runs once per side each time |
| `handler` | `fork` inside the handler block of an exception; both sides return from the handler |
| `block` | `fork` inside a block that then returns from its method |
| `jump` | A `longjmp` on each side to a `setjmp` made before the `fork`: what a shell does |
| `wide` | `fork` below a function with 48 values alive, more than a method has temporaries. The translator keeps the rest in an Array (a temp vector) |
| `ping 1000 65536` | Parent and child take turns 1,000 times, each counting in its own memory of 64 KiB |
| `shell 100 65536 30`, child first and parent first | 100 times `fork`, exit in the child, `wait4`, 30 calls deep. Two copies of the memory per `fork` when the child runs first; two copies and an exchange when the parent does |

## What a copy has to take along

Copying the contexts and pointing them at the child's instance, which is what
`Context>>copyTo:` does plus one step, is enough for frames of translated C
with few values. `run.sh broken` shows the four cases where it is not:

| Case | With the contexts alone | What `LPChainCopier` copies in addition |
|---|---|---|
| `wide` | Parent and child share the Array with the values that did not fit: the child takes itself for the parent, and a sum comes out wrong | Arrays that a context points to |
| `block` | The child stops with `BlockCannotReturn`: the block's home is the parent's context | Blocks whose home is in the chain, given the copied home |
| `unwind` | The `ensure:` block of the child runs on the parent's instance (counts: child 0, parent 2) | The same: the block's receiver |
| `handler` | The child returns into the parent's chain and goes on as the parent; the parent never runs again | Exceptions, with their contexts mapped |

And one thing outside the chain: whatever remembers a context has to be
pointed at the copy. Here that is the table of `setjmp`
(`LPForkProgram>>mapContextsWith:`).

The first row matters most. It is not about Smalltalk code that could be
written differently: a translated function produces it by being large.

## What it does not show

- Nothing of the kernel: `dup_mmap`, `switch_mm`, the places in
  `mm/nommu.c` that assume one owner. Those were checks 2 to 4 of decision
  0018, and were never made: the kernel got the other form, which needs
  none of them. What runs under the real kernel is in
  [tools/user](../../tools/user) (`fork.c`, `forks.sh`).
- `execve` in the child. The child exits where it would call it; both drop
  the claim on the memory.
- Signals, and a `fork` from a signal handler.
- Whether a frame was running machine code at the moment it was copied
  cannot be read from the image. What is read is that its method had machine
  code, and that it was compiled before the call. In these runs every
  method of the chain had machine code except `_start`, the bottom frame,
  which the JIT never compiled (11,033 bytes of bytecode: the JIT does
  not try a method of more than about 2,170 bytes, because it allots 15
  abstract instructions for each and has room for 32,768, and primitive 216
  does not say so). So a copied chain had frames of both kinds.
