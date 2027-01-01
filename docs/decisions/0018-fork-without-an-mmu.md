# 0018 fork without an MMU

- Date: 2027-01-01
- Status: Replaced by
  [0025](0025-a-memory-of-its-own-for-every-process.md), a fifth option
  that was not among the four here: every process has a memory of its
  own. Option 3 was the working plan until then; its half in the image,
  the copy of a chain of calls, is what 0025 uses. Its half in the kernel
  was not built
- Decided by: two of three independent reviews; the third chose option 2
  (the maintainer delegates choices of this kind to them)

## What was decided

How this Linux gets `fork`. There are four options. The choice is
option 3, "copy at fork, exchange at the switch", as a working plan.
The review that disagreed chose option 2, because its cost at a switch does
not grow with the memory of the process, which matters where a parent and a
child take turns through a pipe.

Choosing it accepts three things:

- a change to `mm/nommu.c`, a generic file of the kernel, carried on our
  branch ([0015](0015-arch-pharo-starts-from-mainline.md) prefers to carry
  none);
- that a `fork` costs time and memory in proportion to the writable memory
  of the process, not to what the child changes: about 1.5 ms for a shell
  holding 1 MiB to run one command, about 12 ms for one holding 8 MiB
  ([measured](#what-was-tried) on a stand-in for the kernel);
- that a few paths of the kernel that read another process's memory have
  to be refused or redirected while a parent and its child share addresses
  ([limits](#3-copy-at-fork-exchange-at-the-switch)).

If it turns out wrong, the way out is option 4, and the half that was
built and tried, the copy of the chain of calls, is needed there
unchanged.

| | 1 Inside the emulator | 2 Addresses relative to a base | 3 Copy and exchange | 4 An MMU made of software |
|---|---|---|---|---|
| Who gets `fork` | x86-64 programs under one emulator | Every program built for this machine | Every program built for this machine | The same, with copy-on-write, every kind of `mmap`, a stack that grows |
| A program that never forks pays | Nothing | One addition on every memory access | Nothing | A lookup on every memory access |
| A `fork` costs | The emulator's own copy of its guest | One copy of the process's memory | One copy; then an exchange at each switch while both are alive | A copy of the page tables; a page when it is written |
| What changes | Each emulator, as a patch | The translator, the kernel's access to user memory, and a memory manager of our own in place of `mm/nommu.c` | One hook in `arch/pharo` and `mm/nommu.c` | The kernel's configuration, page tables and faults in `arch/pharo`, the memory accessors of user code |
| Tried so far | Nothing | Nothing | The image's half, on a stand-in for the kernel: it works | Nothing |
| If it fails | Option 3; the main road needs it anyway | Option 4 | Option 4 | Stay with `vfork`: only programs written for a kernel without an MMU run |

## Context

`arch/pharo` is a port without an MMU. User memory is part of the kernel's
one linear memory, and the kernel reads and writes it with plain copies
([user-space.md](../design/user-space.md#memory)). On such a kernel there
is `vfork` and there are threads, and there is no `fork`: the `fork` system
call answers `EINVAL`, and a `clone` without `CLONE_VM` gets an address
space with nothing in it, because `dup_mmap` in `mm/nommu.c` copies no
mapping (read in v7.4).

A shell built for such kernels gets by. busybox has one, `hush`. Its
`ash` does not: its configuration says `depends on !NOMMU` and its source
stops the build with "ash will not run on NOMMU machine"
([ash.c](https://github.com/mirror/busybox/blob/master/shell/ash.c)).
Everything past the busybox shell assumes `fork`: the init scripts and the
package manager of a small distribution, `bash`, and an emulator such as
blink, which implements its guest's `fork` by calling its host's
([syscall.c](https://github.com/jart/blink/blob/master/blink/syscall.c)).
So `fork` decides how much user space this Linux carries. It is not a
matter of one guest system.

Why a copy does not work as things are: memory holds addresses. A pointer
that a program stored in its heap or on its stack is a position in the
shared linear memory. Copy the program's memory elsewhere and every such
pointer in the copy still points into the original.

The base in [0017](0017-executables-are-loaded-by-the-image.md) does not
change that. It makes the *code* independent of where the variables are,
so that one class serves many processes. The addresses that the code
computes and stores are still absolute.

What `fork` needs besides memory is the same in every option below: the
child's chain of calls, which here is a chain of contexts, copied, and a
copy of the program's instance, to which the copied contexts are made to
point. Code is methods and is never copied. This part was built and tried.

## What was tried

[experiments/fork-copy](../../experiments/fork-copy), 2027-01-01. A program
without a C library forks on a stand-in for the kernel written in
Smalltalk, which does what the kernel and the image would do between them
under option 3. No Linux is in it. Numbers and how they were taken:
[measurements](../measurements.md#fork-on-a-stand-in-for-the-kernel).

**A copied chain runs, in the parent and in the child.**

- Both return through 11, 101 and 1,001 calls. Each frame checks a value it
  kept in a temporary of its method and a variable it kept in memory, which
  the child had overwritten in its own copy. With parent and child taking
  turns at every return (2,002 exchanges of memory), no value is wrong.
- Nearly every method of a chain had been compiled by the JIT before the
  calls were made; the one at the bottom never was. So a chain held frames
  of both kinds.
- Between the frames of C there may be Smalltalk: an unwind context
  (`ensure:`), a handler context (`on:do:`), a block that returns from its
  method, an exception that is being handled. Both sides leave through each
  of them correctly, by returning and by an exception. Each side's
  `longjmp` reaches its own copy of a `setjmp` made before the `fork`,
  which is what a shell does.

**The copy has to take more than the contexts.** `Process>>copyStack` and
`Context>>copyTo:` copy the contexts and share everything the contexts
point to. With that alone, four of the cases go wrong, each in the same way
every time:

| What the chain holds | With the contexts alone | The copy also needs |
|---|---|---|
| A translated function with more values alive than a method has temporaries (40). The translator keeps the rest in an Array | Parent and child write to one Array: the child takes itself for the parent, a sum is wrong | Arrays that a context points to |
| A block that returns from its method | The child stops with `BlockCannotReturn` | Blocks whose home is in the chain, with the copied home |
| An `ensure:` block | The child's block runs on the parent's instance | The same: the block's receiver |
| An exception being handled | The child returns into the parent's chain and goes on as the parent; the parent never runs again | Exceptions, with their contexts mapped |
| A remembered context (`setjmp`) | (it cannot work) | The table that remembers, mapped |

The first row is the one that cannot be avoided by writing the Smalltalk
side carefully: a C function produces it by being large. The copier that
does all of this is 140 lines.

**What it costs.** On a rented machine with nothing else running (arm64;
on x86-64 every figure but `memcpy` was within a fifth of these):

| | |
|---|---|
| Copy a chain of 16, 106, 1,006 contexts | 0.06, 0.39, 3.6 ms: 3 to 4 µs a context |
| Copy 1 MiB inside the kernel's memory, with the primitive a ByteArray has | 0.46 ms. It moves one byte at a time |
| The same with the C library's `memcpy`, called from the image | 0.03 ms |
| The same with a loop of translated C over 32-bit words | 4.4 ms |
| One switch between a parent and a child that both keep running: 64 KiB, 1 MiB, 8 MiB, 16 MiB of writable memory | 0.09, 1.4, 11, 23 ms (three copies each). Without the exchange: 0.001 ms |
| `fork`, exit in the child, `wait4`, from 30 calls deep, child runs first: 64 KiB, 1 MiB, 8 MiB | 0.24, 1.5, 12 ms |
| The same, parent runs first | 0.33, 2.9, 24 ms |

Who runs first after `fork` decides between two copies and two copies plus
an exchange.

**What a shell would pay.** One command is one `fork`; a pipeline of two is
two. How much writable memory busybox `ash` or `bash` holds on this machine
is not known, because neither has been built for it; the three sizes are
meant to bracket it. At 1 MiB, `(cd /; pwd) | cat` spends about 3 ms on
its two forks. A parent and a child that both keep running and talk
through a pipe are the expensive case: at 1 MiB, each turn costs 1.4 ms,
more than a thousand times the switch itself.

**Found on the way.** A child of `vfork` that returns from the function
that called `vfork` and then calls anything overwrites the variables its
parent's frames keep in memory: the parent found all 11 of 11 changed.
[user-space.md](../design/user-space.md#vfork-clone-and-execve) said the
child may return; it says now that it may not.

**Not tried.** Everything in the kernel: `dup_mmap`, the hook at the
switch, the single-owner assumptions of `mm/nommu.c`. `execve` in the
child (the child exits in its place). Signals. A real shell.

## Options

### 1. Inside the emulator

An emulator keeps its guest's memory behind its own page tables. It can
serve the guest's `fork` itself: copy the guest's memory and registers,
and run the copy as a second task that shares the emulator's memory
(`clone` with `CLONE_VM`, which this kernel has).

- **What runs:** `fork` in programs under that one emulator, so the x86-64
  distributions. Nothing built for this machine: not `ash`, not a musl
  distribution.
- **Good for:** the demonstrations, if they were the only goal. No change
  to the kernel, the translator or the image.
- **Cost:** a change to each emulator, carried as a patch on someone
  else's code. blink's descriptor table, locks and global variables rely
  on the host's `fork` copying all of them. The size of the change was
  not estimated. It is development for a demonstration alone.
- **Check:** the check of the distribution stage in the plan.
- **If it fails:** nothing is lost but the patch. The main road still
  needs one of the other three.

### 2. Addresses relative to a base, per process

Every address in user code is an offset into the process's own range.
Translated user code adds the base, a variable of the instance, at each
access, and so does the kernel when it copies to or from user memory.
`fork` copies the range to another place; stored pointers stay right
because they are offsets. This is segmentation: a base and a limit.

- **What runs:** `fork` for every program built for this machine, and for
  emulators on top, unchanged.
- **Good for:** a parent and a child that both keep running pay nothing at
  a switch. A process could also be moved, which would let it grow and let
  memory be compacted.
- **Cost:** one addition on every memory access of every user program,
  forking or not; a second addressing form in the translator; an access
  path of the kernel's own in place of `UACCESS_MEMCPY`. And the larger
  part: `mm/nommu.c` hands out kernel addresses from `mmap`, which would
  lie outside the range, so user memory needs a manager of its own in
  place of that generic file. Mapping one file into two processes is not
  possible with one range each.
- **Check:** time the test functions with the extra addition; then the
  `fork` checks under option 3.
- **If it fails:** option 4. The addition in the translator becomes the
  place where the lookup goes; the memory manager is thrown away.

### 3. Copy at fork, exchange at the switch

The child keeps the parent's addresses. Of the address spaces that claim
the same range, only one is *in place* at a time; the others wait in save
areas elsewhere in kernel memory.

- At `clone` without `CLONE_VM`, the child's address space gets the
  parent's list of mappings, pointing at the same regions. The contents of
  the writable private ones are copied to a save area. Shared mappings
  are not copied; they stay shared, as they should.
- When the scheduler switches to an address space that is not in place
  (`switch_mm`, a hook of the architecture), the range and that address
  space's save area exchange their contents. The save area now holds the
  one that left. One save area per additional process is enough.
- `execve` or `exit` drops a claim. The last claimant is put in place, by
  one copy if it was not, and nothing is copied any more.
- Threads and `vfork` share one address space and never exchange. Memory
  mapped after the `fork` belongs to one side and is never exchanged.
- The image copies the chain of contexts and the instance, with what the
  table above lists, when the kernel makes the child's thread. The child's
  thread enters the copy with 0 as the result of its system call.

This machine has one processor, so only one process runs at a time
anyway, and the usual life of a child is short: it calls `execve` or
exits.

- **What runs:** `fork` for unchanged programs built for this machine, and
  under them emulators that call `fork`, also unchanged.
- **Good for:** everything that does not fork. Addressing, the translator,
  the kernel's access to user memory and the speed of every program stay
  as they are. Parent and child are at the same addresses, so one class
  serves both even before the base-relative form of 0017 exists. It can be
  taken out again without touching the translator or any program.
- **Cost:** copying in proportion to the writable memory of the process,
  not to what it changed: the figures above. Memory: one more copy of the
  process per child. By these figures, an emulator holding a guest of a
  hundred MiB would spend more than a tenth of a second on each exchange.
- **Cost in the kernel:** the hook in `arch/pharo`, and changes to
  `mm/nommu.c`, a generic file: `dup_mmap` has to copy the list of
  mappings, and the places that assume a private mapping has one owner
  have to be visited (shrinking a mapping stops at
  `BUG_ON(region->vm_usage != 1)`). Not sized.
- **Limits:** the kernel is right whenever it reaches user memory as the
  current task, which includes kernel threads that adopt an address space
  (`kthread_use_mm` switches to it). It is wrong where it reaches memory
  that is not in place: `/proc/<pid>/cmdline` and `ptrace` of a waiting
  parent or child read the other's bytes, and pages pinned for direct I/O
  would be written while the wrong process is in place. Those paths have
  to copy from the save area or be refused while a range has two
  claimants.
- **Check:** in this order.
  1. Done on the stand-in: the two measurements "Copying a context chain"
     and "Copying user memory" ([plan](../design/plan.md#what-to-measure)).
  2. A program without libc forks under the real kernel; the child changes
     a variable, prints it and exits; the parent waits and prints the old
     value. Fixed expected lines, as for the small init. The program of the
     experiment can be the one.
  3. Parent and child pass a byte back and forth through two pipes 1,000
     times, each counting in its own memory. Both counts are right; the
     time per switch is recorded for 64 KiB and 16 MiB of memory.
  4. busybox `ash` prints the output of `(cd /; pwd) | cat`, with a
     counter of exchanges and bytes in the log.
- **If it fails:** by what fails.
  - The exchange is too slow (the condition is under "When to turn back"):
    first make the copy faster, which changes nothing else. The primitive
    moves single bytes; `memcpy` was 12 to 18 times faster, and the VM can be
    given a primitive that uses it ([0006](0006-change-the-vm-too.md)).
    Not tried and further off: the
    host has an MMU even though this machine has none, so a primitive
    could exchange two ranges by mapping their pages the other way round,
    without copying. Then option 4.
  - `mm/nommu.c` needs more than a contained change: option 4, which
    changes no generic file.
  - A path of the kernel that reads memory not in place cannot be refused
    or redirected: option 4.
  - In each case the copy of the chain, the instance and the checks 2 to 4
    are kept.

### 4. An MMU made of software

Build the kernel with `CONFIG_MMU`. User code reaches memory through page
tables that its own accessors walk, with a small cache in the instance; a
write to a page that is read-only calls the kernel's fault handler. User
Mode Linux is the model for the kernel's side
(`arch/um/kernel/skas/uaccess.c` walks the tables to copy).

- **What runs:** everything an ordinary Linux has: `fork` with
  copy-on-write, every kind of `mmap`, a stack that grows.
- **Good for:** being Linux as everyone knows it. No generic file changes
  ([0015](0015-arch-pharo-starts-from-mainline.md)), no path of the kernel
  is wrong, a `fork` copies only what is written afterwards, and programs
  are protected from each other.
- **Cost:** every memory access of user code becomes a lookup, several
  operations where there is one (not measured), on a machine where memory
  access is already the next thing to be made faster
  ([performance.md](../design/performance.md#order-and-when-to-step-back));
  a larger kernel to translate and boot; page tables, faults and
  table-walking access in `arch/pharo`. 0017 called this "a different
  project", and it is the largest of the four.
- **Check:** a loop written by hand that reads memory through such a
  lookup, timed against the direct read; the number of functions of a
  tinyconfig kernel with an MMU; then checks 2 to 4 of option 3.
- **If it fails:** there is no further option here. `fork` is given up,
  the shell stays `hush`, and the stages after it shrink to programs
  written for a kernel without an MMU
  ([plan](../design/plan.md#after-the-shell)).

## Decision

**Option 3**, as a working plan, to be confirmed by its checks 2 to 4.

- It is the smallest thing that gives real `fork` to programs built for
  this machine. That is what the main road needs, and the demonstrations
  then need nothing of their own.
- Programs that do not fork pay nothing. Options 2 and 4 make every
  memory access of every user program slower.
- Its half in the image exists and works; what a shell pays for a command
  is measured and small.
- What it costs in the kernel is confined to one hook and one generic
  file, and can be taken out again.
- Option 1 is not taken: it serves a demonstration only. Option 2 is not
  taken: it pays on every access and still needs its own memory manager,
  without giving what option 4 gives.
- Option 4 is where to go if option 3 fails, and nothing built for
  option 3 on the image's side is lost by going there.

Two smaller choices come with it:

- **The child runs first** (three of three reviews). It halves what a
  `fork` followed by `execve` costs. The kernel at hand has no setting for
  it (no `child_runs_first` was found under `kernel/` and `include/`). The
  way to try first is the wait that `vfork` already has
  (`wait_for_vfork_done()` in `kernel/fork.c`): the parent sleeps until the
  child calls `execve`, exits, or is switched away from for the first time.
  The last of the three is what keeps a child that waits for its parent
  from hanging both. A boot parameter turns it off. If it cannot be done,
  the parent-first figures apply, and nothing becomes wrong.
- **The copy takes Arrays, blocks and exceptions along**, as the
  experiment's copier does, and does not rely on the Smalltalk side of a
  user program being written without blocks.

## What comes first

The half in the kernel has not been tried under any option, and it can
still overturn the choice. So the next step is the smallest program without
a C library that forks under the real kernel (check 2). Only then come the
rest of the hook, `memcpy` for the copies, and a real shell. The first
shell, `hush`, does not wait for any of this: it uses `vfork`.

## When to turn back

- If, in check 4 and in the init scripts of the small distribution, more
  than a third of the time is spent exchanging memory after the copy was
  made as fast as `memcpy`: build the lookup of option 4 by hand, measure
  it, and choose again.
- If the single-owner assumptions in `mm/nommu.c` turn out to need more
  than a contained change: option 4, which changes no generic file.
- If a copied chain that works on the stand-in cannot be made to work
  under the real kernel: no option here works as written, and `fork` waits
  for a way to rebuild the chain.

## Open

- Whether the exchange can be made without copying: with the linear memory
  outside the image's heap and backed by a file in memory, a switch could
  remap the host's pages (`mmap` with `MAP_FIXED`), and its cost would no
  longer grow with the memory of the process. Not tried, and not known to
  be possible: today the linear memory is a ByteArray in the heap.
- Whether option 3 has been built for Linux before was not searched for.
  The idea is old: on the PDP-7, where processes "were swapped between
  main memory and the disk", the first `fork` was "a fork call that copied
  the current process to the disk swap area"
  ([Ritchie, The Evolution of the Unix Time-sharing System](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).
  Later systems without an MMU were not looked up.
- Read-only private mappings need no save area if nothing writes to them,
  and nothing here can stop a program from writing. Whether to trust the
  protection bits is open.
- How much of a stack to copy. Below the stack pointer nothing is alive,
  and the kernel knows the stack pointer of a task that is not running.
  The experiment copies the whole range.
- Where the save areas are: in the kernel's memory, where the kernel
  accounts for them, or in the image, where they do not use it up.
- `setjmp` and `longjmp` for user programs do not exist yet
  ([user-space.md](../design/user-space.md#open)). Whatever they remember
  has to be mapped by the copy; the experiment did it for a table of
  contexts.
- A `fork` from a signal handler, and a `fork` in a process with several
  threads, were not thought through.
