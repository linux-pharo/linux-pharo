# 0025 Every process has a memory of its own

- Date: 2027-01-01
- Status: Working plan; built, and checked on two machines
  ([below](#what-was-built))
- Decided by: three independent reviews that agreed (the maintainer
  delegates choices of this kind to them), after the form was measured on
  the stand-in for the kernel and had booted under the real one
- Replaces the working plan of
  [0018](0018-fork-without-an-mmu.md) (option 3, copy at fork and exchange
  at the switch) and takes up the option that
  [0017](0017-executables-are-loaded-by-the-image.md) set aside

## What was decided

The memory of a user program is no longer part of the kernel's linear
memory. Every process has a `ByteArray` to itself. An address of a program
is an offset into the memory of its process, so every process sees its
stack and its variables at the same addresses. The kernel reaches that
memory only through its accessors for user memory (`copy_from_user`,
`copy_to_user`, `get_user`, `put_user`, `clear_user`, `strncpy_from_user`,
`strnlen_user`), and on this machine those are calls to the image.

With that, `fork` is a copy of one `ByteArray` and of the chain of calls,
a switch between processes costs nothing, and no program can read or
write the memory of another or of the kernel.

| | Copy and exchange (0018, option 3) | A memory of its own (this record) |
|---|---|---|
| A `fork` copies | The process's writable memory, once or twice | The process's memory, once |
| A switch between a parent and a child that both run | Three copies of that memory | Nothing |
| A program hands the kernel an address outside of its memory | The kernel reads or writes itself or another process | The system call answers `EFAULT` |
| A program's own load or store outside of its memory | It reads or writes the kernel or another process | It reaches nothing, and the process gets `SIGSEGV` ([below](#errors-in-a-programs-own-code)) |
| A word read from or written to user memory by the kernel | A load or a store in place | A call to the image: 4 to 9 ns more |
| Generic files of the kernel that change | `mm/nommu.c` | None |
| Memory shared between processes (`MAP_SHARED`) | Stays shared | Refused |
| Another process's memory (`/proc/PID/cmdline`, `ptrace`) | Readable, wrong while a relative by `fork` is in place | Not readable yet |
| Tried under the real kernel | No | Yes: `fork` in the C library, busybox `ash` |

## Context

[0018](0018-fork-without-an-mmu.md) chose how this Linux gets `fork`: the
child keeps the addresses of its parent, and whoever is not running has
its memory in a save area, exchanged at the switch. Its half in the image,
the copy of a chain of contexts, was built and works. Its half in the
kernel was never tried, needs a change to `mm/nommu.c`, and leaves what
this Linux lacked most after `fork`: any protection between processes.

[0017](0017-executables-are-loaded-by-the-image.md) had looked at a
memory per process and left it out in one paragraph, for two reasons:
every access of the kernel to user memory would go through the image, and
a file could not be mapped into two processes. Three things have changed
since then.

- The kernel's copies are calls to the image already.
  `memcpy` has had no body in the kernel since the image took over the
  block copies ([kernel-port.md](../design/kernel-port.md#copying-memory)),
  so `copy_from_user` of a buffer was a call before and is a call now.
  Only single words were loads and stores in place.
- The kernel already treats the two address spaces as different things.
  Every access to user memory in generic code goes through `asm/uaccess.h`,
  because on the machines that select `ALTERNATE_USER_ADDRESS_SPACE`
  (s390, sparc64, parisc) a user address and a kernel address can be the
  same number and mean different memory. A port that answers those
  accessors with something other than a plain copy is therefore an
  ordinary port, not a second memory manager.
- A file mapped into two processes does not work today either, except
  for files of the RAM file system
  ([nommu-mmap.rst](https://github.com/torvalds/linux/blob/master/Documentation/admin-guide/mm/nommu-mmap.rst)).

So the option was measured on the stand-in that 0018 used, then built.

## What was tried

### On the stand-in for the kernel

[experiments/fork-copy](../../experiments/fork-copy) got a second form
(`FORK_FORM=own`): a fork copies the parent's memory into a `ByteArray`
for the child's instance, and a switch changes which memory the stand-in
reads and writes. The same 14 cases print the same lines in both forms, on
arm64 and on x86-64. Numbers and how they were taken:
[measurements](../measurements.md#a-memory-of-its-own-for-every-process).
On a rented machine with nothing else running (arm64; x86-64 was within a
fifth of these):

| | Copy and exchange | A memory of its own |
|---|---|---|
| One switch between a parent and a child that both run, 64 KiB, 1 MiB, 8 MiB | 0.09, 1.5, 12 ms | 0.0004 and 0.001 ms; not told apart from the fork at 8 MiB |
| The memory's part of one `fork`, child first | 0.07, 1.0, 13 ms (two copies) | 0.03, 0.46, 3.9 ms (one copy) |
| The same, parent first | 0.16, 2.4, 24 ms (and an exchange) | the same as child first |
| `fork`, exit in the child, `wait4`, from 30 calls deep, child first | 0.28, 1.6, 13 ms | 0.20, 0.63, 4.1 ms |
| The same, parent first | 0.37, 3.0, 24 ms | the same as child first |
| One word read from or written to user memory | 1 ns | 10 ns (x86-64: 4 to 6 ns) |
| 16, 256, 4,096 bytes | 16, 123, 1,840 ns | 18, 126, 1,860 ns |
| A string of 24 characters taken from user memory | 163 ns | 154 ns |

Two things were found on the way and are part of the decision.

- **A fork must not allocate.** With a new `ByteArray` for every child,
  the copy of 1 MiB took 4 ms and that of 8 MiB 49 ms, ten times the copy
  itself: a large `ByteArray` is new memory from the host every time, and
  what the children leave behind is freed only by a full garbage
  collection. The memory of a process that has ended is therefore kept
  and is the next child's. Then a fork costs its one copy; the figures
  above are taken that way.
- **`ByteArray>>copy` must not be used for it.** When the VM has no free
  chunk of the size, its primitive fails instead of asking for more
  memory, and the image's `shallowCopy` then copies one byte at a time in
  Smalltalk: 234 ms for 16 MiB, where a new `ByteArray` and one block copy
  take 8 ms.

What the kernel pays for user memory stays far below the line that was set
before measuring, a tenth of the time of the shell's loop or of `grep`:
the shell's loop makes 1.1 system calls a round and `grep` 290 in all
([performance.md](../design/performance.md)), so nine nanoseconds a word
are less than half a percent there.

### Under the real kernel

It booted at the first attempt. What runs is under
[What was built](#what-was-built).

## Options

### 1. Copy at fork, exchange at the switch

[0018](0018-fork-without-an-mmu.md), option 3, the working plan until
now.

- **Good for:** memory that processes share stays shared, and the kernel
  keeps its account of user memory.
- **Cost:** a switch between a parent and a child that both run costs
  three copies of the process's memory, which is what a pipeline pays at
  every turn; `mm/nommu.c` changes; nothing is protected. Its kernel half
  is not built.

### 2. A memory of its own for every process

This record.

- **Good for:** `fork` at the cost of one copy, switches that cost
  nothing, protection, no generic file changed, and programs that need no
  relocation at all: the base of
  [0021](0021-programs-as-method-files.md) is the same number in every
  process.
- **Cost:** what is listed under [What is lost](#what-is-lost). A word
  read or written by the kernel is a call. The kernel does not see how
  much memory its processes use.

### 3. An MMU made of software

[0018](0018-fork-without-an-mmu.md), option 4: page tables that the image
walks on every access of user code.

- **Good for:** everything an MMU gives: copy-on-write, shared mappings,
  a stack that grows.
- **Cost:** a lookup on every memory access of every user program, and
  the largest change of the three. Nothing of it is built.

Option 2 is the first half of option 3. Once the kernel reaches user
memory only through its accessors, a table of pages can be put behind
those accessors and behind the loads and stores of translated user code
without the kernel noticing.

## Decision

Option 2.

- It is the only one of the three that has run a shell that forks.
- It gives protection, which copying and exchanging never would.
- What it costs the road that exists, `vfork` and `execve` in the first
  busybox, is measured and within the line that was set: the boot to the
  prompt within 2%, ten times `/bin/true` a tenth quicker, the shell's
  loop 1 to 3% slower by the middle value and the same by the least
  ([measurements](../measurements.md#under-the-real-kernel)). On top of
  the work published since, with a new VM, none of these is slower by as
  much as 1%, and a compiler that builds a kernel is 3 to 6% quicker
  ([measurements](../measurements.md#on-top-of-the-network-and-the-new-vm)).
- It changes no generic file of the kernel, so
  [0015](0015-arch-pharo-starts-from-mainline.md) holds without an
  exception.
- What it loses can be added later without undoing it.

Decided with it:

- **`fork` and `vfork` stay two things.** `vfork`, `posix_spawn`,
  `system` and `popen` share the parent's memory and copy nothing, as
  before. The C library's `posix_spawn`, GNU make and the driver of gcc
  start their children that way (read in their sources: musl
  `src/process/posix_spawn.c`, make `src/job.c`, libiberty
  `pex-unix.c`). What copies is a shell: `ash` and `bash` call `fork` for
  every command, and copy the shell's own memory.
- **The memory of a process is one `ByteArray` that grows.** The stack
  comes first, above one unused page, then the variables, then what the
  program maps. When it has to grow, a `ByteArray` half as large again
  takes its place.
- **`mmap` is answered by `arch/pharo`.** The system calls of
  `mm/nommu.c` hand out the kernel's pages; the table of system calls
  points at `arch/pharo/mm/user.c` instead, which asks the image. The C
  library is unchanged.
- **The C library and busybox are unchanged.** A second busybox with
  `ash`, built as for a kernel with an MMU, is added to the initramfs
  beside the first.

## What is lost

| What | Today | How it comes back |
|---|---|---|
| Memory shared between processes: `mmap` with `MAP_SHARED`, System V and POSIX shared memory | Refused with `ENODEV` | With pages behind the accessors (option 3 for user code): a shared page is one object in two tables |
| Another process's memory: `/proc/PID/cmdline`, `/proc/PID/environ`, `/proc/PID/mem`, `ptrace` | Empty; `ps` shows the name in brackets | A hook of a few lines in `__access_remote_vm()` of `mm/nommu.c` that asks the image for a memory by its handle. It is the one place where a generic file would change |
| The kernel's account of user memory: `VmSize` in `/proc/PID/status`, `RLIMIT_AS`, whom to end when memory runs out | The image counts instead: it can be given a limit for all processes together and answers `ENOMEM` to `fork`, `execve` and `mmap` beyond it | `arch/pharo` can report what the image counts |
| `MAP_FIXED` | Refused | With pages |
| `mremap` | `ENOMEM`; the C library allocates anew and copies | With pages |
| A file mapped privately | A copy of that part of the file, read when it is mapped, as without an MMU | |
| Copy-on-write | A `fork` copies everything | With pages: then only what is written is copied |

The plan to tell the VM which object is the memory assumed one memory. It
is given up: an access takes the memory from its receiver
([0019](0019-the-vm-knows-the-linear-memory.md)).

## What was built

In the kernel, all of it under `arch/pharo` (340 lines added, 45
removed; no other file):

- `asm/uaccess.h`: the accessors as calls to the image. `UACCESS_MEMCPY`
  and the generic string accessors are no longer selected.
- `asm/mmu.h`, `asm/mmu_context.h`: an address space holds the image's
  handle of its memory. `init_new_context()` copies the memory when the
  address space is a copy (`fork`), `destroy_context()` drops it,
  `switch_mm()` tells the image which one the running task uses.
- `mm/user.c`: `mmap2`, `munmap`, `mremap`, `brk`, `strncpy_from_user`,
  `strnlen_user`.
- `kernel/binfmt.c`: asks for a memory in place of two mappings.
- `kernel/process.c`: `copy_thread()` accepts a `clone` without
  `CLONE_VM`. And a mistake that a `fork` refused for lack of memory
  brought out: a task that was never started released the host task of
  its maker.

In the image:

- `LPUserMemory`: the memory of a process, what it hands out and takes
  back when a program maps and unmaps, and the reuse of what ended
  processes leave.
- `LPKernelMachine`: the eleven calls for user memory, and
  `pharo_host_task_fork`, which gives the child a copy of the program's
  instance and of its chain of calls.
- `LPChainCopier`, moved here from the experiment.

In the translator: a constant in which the address of the variables
counts with a minus sign, which `ash` has, stopped a program that can be
placed (llvm2pharo, "Placed programs: a constant may hold the address of
the variables any number of times").

What runs, in one boot, on arm64 and on x86-64, in the image that
translates and in the image that only runs
([tools/boot/expected-lines.txt](../../tools/boot/expected-lines.txt),
39 lines then):

- everything that ran before: the eight programs of
  [tools/user](../../tools/user), with `vfork`, signals, `setjmp` and the
  first busybox's shell;
- [`fork.c`](../../tools/user/fork.c) with the C library: what the child
  writes to a variable, to the stack and to the heap stays with the
  child; a child that becomes another program; a child of a child; eight
  children at once; 200 one after the other;
- [`forks.sh`](../../tools/user/forks.sh) in busybox's `ash`: a
  subshell, a pipe, `$(...)`, `( command & )`, `wait`, 200 subshells, a
  loop behind a pipe.

What it costs is in
[measurements](../measurements.md#a-memory-of-its-own-for-every-process).
In short, on arm64: a child by `vfork` and `execve` takes 1.3 ms whatever
the size of its parent; a `fork` adds 0.46 ms for each MiB of the parent,
so `fork` and `execve` take 1.4 ms from a small program, 1.9 ms from one
of 1 MiB and 5.2 ms from one of 8 MiB; a subshell of `ash` takes half a
millisecond. `ash` runs pipes and command substitutions a third to two
thirds quicker than the first busybox's shell, which has to start a
program for each.

### Errors in a program's own code

The `ByteArray` refuses an address outside of it, which is an error in the
image. At first that error stopped the whole machine. Now it is the
process's own, as on any Linux:

- **Nothing was added to a load or a store**, nor to any other path a
  working program takes. The error travels to the bottom of the task's
  process, where errors were always caught; there the machine looks whether
  the task ran user code or the kernel's. An error in the kernel's code
  stops the machine as before.
- For user code, the program's calls are brought back to the function that
  failed, and the kernel is called on top of it: `pharo_user_fault()`
  (`arch/pharo/kernel/traps.c`) does what a trap does elsewhere, down to
  the line in the log. `SIGSEGV` for an address and for a call of a function
  that does not exist, `SIGFPE` for a division by zero, `SIGILL` for code
  that is none.
- A handler runs as for every other signal. It can leave with `siglongjmp`;
  when it returns, what failed is done again, so a handler that maps the
  missing memory works.
- **What is not noticed** is a wrong address inside of the process's
  `ByteArray`: the unused page at 0, memory that was unmapped, the room a
  memory has grown ahead. A store through a null pointer therefore does
  nothing, where another Linux ends the program. To notice it, every load and
  store would have to compare twice, or an address could no longer be the
  offset. A null pointer handed to a system call is refused with `EFAULT`.

The boot, the shell's loop and the build of a kernel inside take the same
time within 2%
([measurements](../measurements.md#with-an-error-that-ends-the-process-and-not-the-machine)).
[`fault.c`](../../tools/user/fault.c) and
[`faults.sh`](../../tools/user/faults.sh) check this in every boot. How it
works is in [user-space.md](../design/user-space.md#errors-in-a-programs-code).

## When to turn back

- If the road that existed before becomes more than 3% slower (the boot
  to the prompt, ten times `/bin/true`, the shell's loop, in the first
  busybox): find what costs it before anything else is built on this.
- If a `fork` of the shell that builds the kernel costs more than its
  `execve`: put pages behind the accessors, so that only what is written
  is copied. Not option 1: it would bring the exchange back.
- If generic code turns out to follow user addresses without the
  accessors in more places than `__access_remote_vm()`: list them first.
  None was met in the boot and the tests above.

Turning back altogether is a revert of the commits under `arch/pharo` and
in the image; nothing else depends on them yet.

## Open

- A wrong address inside of the process's own memory, the null pointer
  first of all, is not noticed when the program itself uses it
  ([above](#errors-in-a-programs-own-code)).
- What a process costs that grows far: growing copies the memory into a
  new `ByteArray`, half as large again each time, and a new `ByteArray` is
  what is expensive. 32 MiB in pieces of 64 KiB took 0.1 s, and TinyCC
  compiles a kernel no slower than before; a compiler that needs hundreds
  of megabytes was not tried.
- `fork` in a process with several threads (there are no threads yet),
  and from a signal handler (the copy maps the task as well as the
  instance, and was not tried).
- A child that finds no memory gets `ENOMEM` from `fork` and a null
  pointer from `malloc`, tried under the kernel with a limit set by hand.
  Nothing sets a limit in an ordinary boot, and `execve` without memory
  ends the process, since the old program is gone by then.
- `execve` that fails after the image has made the memory.
- Whether the memories should live outside the image's heap. A `fork`
  could then be left to the host's own copy-on-write, and the cost of a
  copy would go. Not tried; today every memory is a `ByteArray` in the
  heap.
- `/proc/PID/cmdline`: the hook above, or the arguments kept by
  `arch/pharo` where the loader writes them.
