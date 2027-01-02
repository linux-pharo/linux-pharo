# 0028 A thread is another instance of the program, in the same memory

- Date: 2027-01-02
- Status: Proposed; built
- Decided by: not decided; proposed while bringing POSIX threads to user
  programs ([plan](../design/plan.md#the-main-road))

## Context

A process has a memory of its own
([0025](0025-a-memory-of-its-own-for-every-process.md)) and its program is an
instance of a class. `clone` with a stack for the child, which is what
`pthread_create` uses, was refused. What had to be chosen: what a second
thread is in the image and where it starts, where its thread-local variables
are, what makes an atomic operation atomic, what the kernel's futex needs,
and how a thread is canceled where code has no addresses.

## Decision

**A thread is another instance of the program's class**, in the same
`ByteArray`, with a stack pointer and a thread pointer of its own, run by a
task of its own. Nothing of the caller's calls is copied.

**It starts in a function that the word at its stack pointer names**, with
the stack pointer as its argument: what `_start` is for the first thread. The
C library puts the word there. The same holds for every `clone` with a stack,
with or without `CLONE_VM`, so `posix_spawn` takes this way too and needs no
copy of the calls any more.

**Thread-local variables lie below the thread pointer**, at distances that
the translator knows ("variant II" of the ELF documents, which is what musl
does on most machines). The address of one is an instance variable plus a
constant: one addition, as for any other variable. The translator gives the
C library the range of initial values by three symbols, `__tls_start`,
`__tls_end` and `__tls_align`, as a linker script would.

**An atomic operation is a load and a store with no place in between where
another process of the image can run.** The VM looks for other work where a
method is entered and at backward jumps, and the translator emits neither
between the two. This rests on there being one processor.

**The futex is the kernel's own.** It is right for this machine after one
line outside of `arch/pharo` (next section).

**A cancellation point says in memory how far its system call is.** Elsewhere
the handler of the cancellation signal compares the program counter with two
labels around the system call. Here the C library passes the machine the
address of a word (`__pharo_syscall_cp`); the handler changes the word, and
the machine then does not make the call, or not again. When the kernel has
given a result, the machine closes the word before a handler can run, so a
`read` that has taken bytes returns them.

## The one line outside of `arch/pharo`

`kernel/futex/core.c` finds who waits by a key. On a kernel without an MMU
the key is the address alone, because all processes of such a kernel share
one address space. Here they do not: two processes of the same program have
their locks at the same address. With the key as it was, a wake in one
process could go to a thread of another, and the thread it was meant for
would sleep for ever. The process is now part of the key when the
architecture says that every process has a memory of its own
(`CONFIG_NOMMU_PROCESS_MEMORY`, in `arch/pharo/Kconfig`). Nothing changes for
other architectures.

Not taken: a futex of our own in `arch/pharo`, which would repeat all of
`kernel/futex`; and addresses that differ between processes, which would give
up what 0025 decided.

## Not taken

- **A copy of the caller's calls**, as for `vfork`: a thread does not return
  from the calls that made it, so the copy would only be dropped.
- **Emulated thread-local storage** (`-femulated-tls`): a call and a lookup
  for every access, and a second mechanism beside the C library's.
- **Program headers in memory**, where musl looks for the initial values on
  other machines: the image would have to write an ELF structure that
  nothing else here has.
- **Locks in the image** in place of plain memory (a `Semaphore` for a
  mutex): the C library's own code works unchanged, and a lock without
  contention makes no system call.

## Consequences

- When one thread makes the memory grow, another `ByteArray` takes its place,
  and a thread that was interrupted in the middle of a statement may hold the
  old one on its stack. It replaces it when it goes on
  (`LPUserProgram>>replaceMemory:below:`). The same repairs two cases without
  threads: a signal handler that maps memory, and one that forks.
- No guard below a thread's stack: this kernel has no page protection, so a
  thread that uses up its stack writes into what lies below.
- 64-bit atomic operations are atomic only while the values stay below 2^60:
  beyond, Pharo's arithmetic enters methods.
- With several processors for one Linux, the third point of the decision
  falls: an atomic operation then needs an instruction of the VM.
- Programs built with the C library from before this need its new version,
  and the C library needs a translator that knows the three symbols;
  `versions.lock` names the set.
