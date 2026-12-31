# 0018 fork without an MMU

- Date: 2027-01-01
- Status: Proposed
- Decided by: not decided; proposed while the stages after the shell were
  planned ([plan](../design/plan.md#after-the-shell))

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
child's chain of calls, which here is a chain of contexts, copied as for
`vfork` ([user-space.md](../design/user-space.md#vfork-clone-and-execve)),
and a copy of the program's instance, to which the copied contexts are
made to point. Whether a copied chain runs is the open measurement
"Copying a context chain" ([plan](../design/plan.md#what-to-measure)).
Code is methods and is never copied.

## Options

### 1. Inside the emulator

An emulator keeps its guest's memory behind its own page tables. It can
serve the guest's `fork` itself: copy the guest's memory and registers,
and run the copy as a second task that shares the emulator's memory
(`clone` with `CLONE_VM`, which this kernel has).

- **What runs:** `fork` in programs under that one emulator, so the x86-64
  distributions. Nothing built for this machine: not `ash`, not a musl
  distribution.
- **Cost:** a change to each emulator, carried as a patch on someone
  else's code. blink's descriptor table, locks and global variables rely
  on the host's `fork` copying all of them. The size of the change was
  not estimated. It is development for a demonstration alone.
- **Check:** the check of the distribution stage in the plan.

### 2. Addresses relative to a base, per process

Every address in user code is an offset into the process's own range.
Translated user code adds the base, a variable of the instance, at each
access, and so does the kernel when it copies to or from user memory.
`fork` copies the range to another place; stored pointers stay right
because they are offsets. This is segmentation: a base and a limit.

- **What runs:** `fork` for every program built for this machine, and for
  emulators on top, unchanged. A process could also be moved, which would
  let it grow and let memory be compacted.
- **Cost:** one addition on every memory access of every user program,
  forking or not; a second addressing form in the translator; an access
  path of the kernel's own in place of `UACCESS_MEMCPY`. And the larger
  part: `mm/nommu.c` hands out kernel addresses from `mmap`, which would
  lie outside the range, so user memory needs a manager of its own in
  place of that generic file. Mapping one file into two processes is not
  possible with one range each.
- **Check:** time the test functions with the extra addition; then the
  `fork` checks under option 3.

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
- `execve` or `exit` drops a claim. The last claimant is put in place and
  nothing is copied any more.
- Threads and `vfork` share one address space and never exchange. Memory
  mapped after the `fork` belongs to one side and is never exchanged.

This machine has one processor, so only one process runs at a time
anyway, and the usual life of a child is short: it calls `execve` or
exits.

- **What runs:** `fork` for unchanged programs built for this machine, and
  under them emulators that call `fork`, also unchanged. Addressing, the
  translator, the kernel's access to user memory and the speed of every
  program that does not fork stay as they are. Parent and child are at
  the same addresses, so one class serves both even before the
  base-relative form of 0017 exists.
- **Cost:** copying in proportion to the writable memory of the process,
  not to what it changed: one copy at `fork`, and an exchange at every
  switch between a parent and a child that both keep running. Guess, not
  measured: negligible for a shell of a few hundred KiB; tenths of a
  second per exchange for an emulator holding a guest of some hundred
  MiB. Memory: one more copy of the process per child.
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
  1. The two measurements "Copying a context chain" and "Copying user
     memory" ([plan](../design/plan.md#what-to-measure)).
  2. A program without libc forks; the child changes a variable, prints
     it and exits; the parent waits and prints the old value. Fixed
     expected lines, as for the small init.
  3. Parent and child pass a byte back and forth through two pipes 1,000
     times, each counting in its own memory. Both counts are right; the
     time per switch is recorded for 64 KiB and 16 MiB of memory.
  4. busybox `ash` prints the output of `(cd /; pwd) | cat`, with a
     counter of exchanges and bytes in the log.

### 4. An MMU made of software

Build the kernel with `CONFIG_MMU`. User code reaches memory through page
tables that its own accessors walk, with a small cache in the instance; a
write to a page that is read-only calls the kernel's fault handler. User
Mode Linux is the model for the kernel's side
(`arch/um/kernel/skas/uaccess.c` walks the tables to copy).

- **What runs:** everything an ordinary Linux has: `fork` with
  copy-on-write, every kind of `mmap`, a stack that grows. No generic file
  changes ([0015](0015-arch-pharo-starts-from-mainline.md)).
- **Cost:** every memory access of user code becomes a lookup, several
  operations where there is one (not measured); a larger kernel to
  translate and boot; page tables, faults and table-walking access in
  `arch/pharo`. 0017 called this "a different project", and it is the
  largest of the four.
- **Check:** a loop written by hand that reads memory through such a
  lookup, timed against the direct read; the number of functions of a
  tinyconfig kernel with an MMU; then checks 2 to 4 of option 3.

## Recommendation

**Option 3**, as a working plan, to be confirmed by its checks.

- It is the smallest thing that gives real `fork` to programs built for
  this machine. That is what the main road needs, and the demonstrations
  then need nothing of their own.
- Programs that do not fork pay nothing. Options 2 and 4 make every
  memory access of every user program slower, on a machine where memory
  access is already the next thing to be made faster
  ([performance.md](../design/performance.md#order-and-when-to-step-back)).
- What it costs is confined to one hook and one generic file, and can be
  taken out again without touching the translator or any program.
- Option 1 is not taken: it serves a demonstration only. Option 2 is not
  taken: it pays on every access and still needs its own memory manager,
  without giving what option 4 gives.
- Option 4 is where to go if option 3 fails.

The first step is common to options 2, 3 and 4 and can start now: copy a
chain of contexts and the instance, and see the copy return.

## When to turn back

- If a copied chain cannot be made to run: no option here works as
  written, and `fork` waits for a way to rebuild the chain.
- If, in check 4 and in the init scripts of the small distribution, more
  than a third of the time is spent exchanging memory: build the lookup
  of option 4 by hand, measure it, and choose again.
- If the single-owner assumptions in `mm/nommu.c` turn out to need more
  than a contained change: option 4, which changes no generic file.

## Open

- Whether option 3 has been built for Linux before was not searched for.
  The idea is old: on the PDP-7, where processes "were swapped between
  main memory and the disk", the first `fork` was "a fork call that copied
  the current process to the disk swap area"
  ([Ritchie, The Evolution of the Unix Time-sharing System](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).
  Later systems without an MMU were not looked up.
- Read-only private mappings need no save area if nothing writes to them,
  and nothing here can stop a program from writing. Whether to trust the
  protection bits is open.
- The order in which parent and child run after `fork` decides how many
  exchanges a `fork` followed by `execve` costs. Running the child first
  is the guess.
