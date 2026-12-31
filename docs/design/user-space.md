# User space: what a program and the kernel agree on

The contract between a user program and the kernel on this machine: how a
system call is made, where a program's memory is, how a program starts and
ends, and how `vfork`, `execve` and signals are meant to work.

**What has run** (2027-01-01): a small `/init` without a C library
([tools/user/init.c](../../tools/user/init.c)), as the first program of
the real kernel. The kernel unpacks the initramfs, `execve` hands the file
to the image, the image translates it and calls `_start`, and the program's
`write` and `exit` system calls go through `pharo_syscall()`:

```
Run /init as init process
init: hello from user space
init: argument /init
init: environment HOME=/
init: environment TERM=linux
init: lines printed 3
Kernel panic - not syncing: Attempted to kill init! exitcode=0x00000000
```

A program with a C library ran the same day: musl, built as bitcode with
a port to this machine, and one `printf` with conversions
([tools/user/hello.c](../../tools/user/hello.c)). The small init starts it
with `execve` when it is done, so one boot shows both, and a second
`execve` in the same process:

```
Run /init as init process
init: hello from user space
init: argument /init
init: environment HOME=/
init: environment TERM=linux
init: lines printed 3
hello from /hello: printf works, 0 arguments, 40 + 2 = 42
```

The same programs run without a kernel against a stand-in that answers a
few system calls ([tools/user](../../tools/user)), which is how a program is
tried quickly. **Signals, `vfork` and `clone` have not run**; where a section is written but not run, or design only, it says so.
The choice of executable format and its reasons are in
[decision 0017](../decisions/0017-executables-are-loaded-by-the-image.md).

## The picture

| Linux | In the image |
|---|---|
| A program (its text) | A class; the program's C functions are its methods. A subclass of `LPUserProgram` |
| A thread of a process | An instance of that class. It holds its own stack pointer |
| The kernel | One object, the kernel machine. Its methods are the kernel's C functions |
| A system call | A message from the instance to the kernel object |
| Memory of all processes and of the kernel | One `ByteArray`, shared |

Code is not in memory, so a program's "text segment" has no address. What
the kernel allocates for a process is its variables and its stack.

## Compiling a program

A program is compiled like the kernel: clang, for the borrowed triple
([0005](../decisions/0005-borrow-the-wasm32-triple.md)), to bitcode.

```sh
clang --target=wasm32-unknown-unknown -O2 -ffreestanding -nostdlib \
	-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
	-c -emit-llvm init.c -o init
```

Several files are joined with `llvm-link`. There is no linker: a function
the program declares and nothing defines is not an error of the build. It
becomes a message to the program's own instance, and the three functions
below are answered there.

## The C library

musl, with a port that has no assembly (`arch/pharo` in the `pharo` branch
of [musl-pharo](https://github.com/linux-pharo/musl-pharo)). It is built as bitcode: every object, `crt1.o` and `libc.a`
([tools/user/musl.sh](../../tools/user/musl.sh)).

- The three functions a program leaves to the machine are the port's whole
  contact with it: `__pharo_syscall` for system calls, `__pharo_get_tp` and
  `__pharo_set_tp` for the thread pointer.
- `_start` is C. It finds `argc` at its argument and calls
  `__libc_start_main` as on any machine.
- **`main`.** A function can only be called with the arguments it has, so
  `main` cannot be called with (argc, argv, envp) whatever it takes. The
  compiler helps: for this triple it names a `main` that takes (argc, argv)
  `__main_argc_argv`. `crt1` calls that name, and the library has a weak
  one that calls a `main` without parameters. A `main` with three
  parameters is not covered.
- Types follow the compiler for the borrowed triple: `size_t` is `unsigned
  long`, `long double` has 128 bits. Structures the kernel reads follow the
  kernel's generic 32-bit interface, as on 32-bit RISC-V.
- Atomic operations are plain C. There is one processor, and a thread is
  taken off it only at a call or a backward jump.
- A crash on purpose (`a_crash`, behind `abort` and failed checks) asks the
  kernel for `SIGSEGV`: address 0 is ordinary memory here, and writing to
  it stops nothing.
- **Joining.** [tools/user/link.py](../../tools/user/link.py) takes the
  program's files, `crt1.o` and the members of `libc.a` that a static link
  would take, joins them with `llvm-link`, makes everything but `_start`
  local and drops what nothing reaches. `hello` takes 37 of the 1,350
  members and has 50 functions. Taking the whole library would be wrong and
  not only large: a member nobody needs can define strongly what a needed
  one defines weakly.
- **Floating point** is not translated. A function that holds a floating
  point instruction is translated all the same and stops if it gets there,
  so `printf` works for integers and strings and stops at `%f`. 340 of the
  library's 1,858 functions touch floating point; 314 of them are in `math`
  and `complex`.
- Missing in the port: `setjmp` and `longjmp`, `clone` and threads,
  cancellation points.

## System calls

**Numbers.** The kernel's generic table (`scripts/syscall.tbl`), in the form
every new 32-bit architecture gets: 64-bit `time_t` only, `statx` and no
`stat`, `clone` and no `fork` or `vfork`, `mmap2`, `llseek`, `fcntl64`. The
same numbers as 32-bit RISC-V.

**The call.** User code calls one function, which it declares and does not
define:

```c
long __pharo_syscall(long nr, long a0, long a1, long a2, long a3, long a4,
		     long a5);
```

Arguments that a system call does not take are passed as 0. There is no
trap instruction and none is imitated.

**The path.**

1. The translated call sends `fn___pharo_syscall:_:_:_:_:_:_:` to the
   program's instance (`LPUserProgram`).
2. That method sends `fn_pharo_syscall:_:_:_:_:_:_:_:` to the kernel, with
   the instance's stack pointer in front. In the kernel this is the C
   function `pharo_syscall()` in `arch/pharo/kernel/syscall.c`.
3. `pharo_syscall()` stores the arguments in the task's `pt_regs`, runs the
   kernel's generic entry work, and calls the handler through the table.
   Every handler has the same type, `long (*)(const struct pt_regs *)`
   (`CONFIG_ARCH_HAS_SYSCALL_WRAPPER`), because a function pointer here can
   only be called with the number of arguments its method has.
4. It runs the generic exit work (signals, rescheduling) and returns the
   result, which is what user code gets.

The user's stack pointer lives in the instance, the kernel's in the kernel
object, so "switch to the kernel stack" is the change of receiver and costs
nothing.

**Values.** Arguments and results are 32 bits. A result from -4095 to -1 is
an error number, as on every Linux. A 64-bit argument is passed as two, the
low half first, without padding; eight system calls are replaced for that
(`truncate64`, `ftruncate64`, `pread64`, `pwrite64`, `readahead`,
`fadvise64_64`, `fallocate`, `sync_file_range`), following Linux/Wasm's
[`sys_wasm32.c`](https://github.com/joelseverin/linux/blob/wasm-7.0/arch/wasm/kernel/sys_wasm32.c).
`fanotify_mark` also takes a 64-bit argument and is not replaced yet.

**Restarting.** A system call that a signal interrupted cannot be restarted
by rewinding an instruction pointer. `pharo_syscall()` calls it again itself
when no handler runs. When a handler has to run first, the restart code is
returned to the `LPUserProgram` method, which runs the handlers and then
sends the same call again. User code never sees a restart code.

## Memory

- User memory is part of the kernel's linear memory. The kernel reads and
  writes it with plain copies (`UACCESS_MEMCPY`), and nothing protects one
  process from another or the kernel from any of them. This is Linux
  without an MMU.
- A program's variables, initialized or not, are one range that the kernel
  allocates when the program starts. Its stack is another. Both are freed
  with the process.
- The stack holds only objects whose address is taken; everything else is
  in method temporaries, and call frames are contexts. 64 KiB plus the
  size of the arguments is allocated. It does not grow.
- The break never moves (`brk` answers the same address), so a C library
  allocates with `mmap`, which follows the
  [rules without an MMU](https://github.com/torvalds/linux/blob/master/Documentation/admin-guide/mm/nommu-mmap.rst).
- A pointer to a function is a number in the table of the program that
  defined it. The kernel stores such a number (a signal handler) and hands
  it back, and never calls it. Numbers start at 2 in a user program: 0 and
  1 are `SIG_DFL` and `SIG_IGN`.

## Starting a program

What `execve` does, in `arch/pharo/kernel/binfmt.c` and the image:

1. The loader shows the first 256 bytes of the file to the image
   (`pharo_host_exec_probe`). The image answers whether it can load a file
   that starts like this. If not, `execve` goes on to the next format.
2. The loader reads the whole file and hands it over
   (`pharo_host_exec_load`). The image reads the program, unless it has
   read the same bytes before, and answers a handle, and the size and
   alignment of the program's variables. The handle names this loading,
   not the file: loading the same file again gives another one.
3. The old program is given up (`begin_new_exec`). From here on a failure
   kills the process.
4. The loader allocates the variables and the stack, and tells the image
   where the variables are (`pharo_host_exec_place`). The image finds or
   makes the class for that address (today the translated methods hold
   absolute addresses, so a class serves one address) and writes the
   variables' initial contents there.
5. The loader writes the arguments to the top of the stack and records the
   handle and the stack pointer (`start_thread`).
6. On the way out of the system call, the kernel asks the image to enter
   the program (`pharo_host_enter_user`). The image forgets the handle,
   drops everything the task was running, makes an instance of the class
   with that stack pointer, and calls `_start`.

In the image this is `LPProgramLoader` and an extension of
`LPKernelMachine` ([src/LinuxPharo-User](../../src/LinuxPharo-User)). When
`execve` fails between steps 2 and 6, the handle stays in the image; nothing
tells the image to drop it yet.

The first program, `/init`, is started by a kernel thread, not by a system
call; the thread's function returns and the same step 6 follows.

**The stack at `_start`**, from the stack pointer upwards, in 32-bit words:

```
argc
argv[0] ... argv[argc - 1]
0
envp[0] ...
0
auxiliary vector: pairs of (type, value), ending with (AT_NULL, 0)
...
16 random bytes
the strings
```

The stack pointer is a multiple of 16. The auxiliary vector holds
`AT_PAGESZ`, `AT_CLKTCK`, `AT_UID`, `AT_EUID`, `AT_GID`, `AT_EGID`,
`AT_SECURE`, `AT_RANDOM` and `AT_EXECFN`. This is the layout of every
Linux, so that a C library's startup code needs nothing special.

**The entry point** is the C function

```c
void _start(long *sp);
```

called with the address of `argc`. On other machines `_start` finds that
address in the stack pointer register and has to be written in assembly;
here it is an argument. `_start` must not return.

## Ending a program

`exit` and `exit_group` end in the kernel's `do_exit`, which does not
return; the task's process in the image is ended with the task. A `_start`
that returns is an error of the program: the image tells the kernel
(`pharo_user_returned`), and the process ends with `SIGILL`, as after a
jump to an address that holds no code.

A function of the program that could not be translated stops the whole
machine when it is called, with the function's name. It should end only the
process; that is not done yet.

## The thread pointer

A C library keeps one pointer per thread. Two more functions that a program
declares and does not define read and write it; it is a variable of the
instance:

```c
unsigned long __pharo_get_tp(void);
void __pharo_set_tp(unsigned long tp);
```

## Signals

Written on both sides (`arch/pharo/kernel/signal.c`,
`LPUserProgram>>runSignalHandlers`), not run: no program has installed a
handler yet.

- The kernel cannot make user code continue somewhere else. When a handler
  has to run, the kernel writes a frame to the user stack (the handler's
  number, the signal number, `siginfo`, `ucontext`) and remembers its
  address in `pt_regs`.
- After every system call, the `LPUserProgram` method asks the kernel for
  such a frame (`pharo_signal_frame`). If there is one, it calls the handler
  as an ordinary function on top of what was running, with as many of
  (signal, info, context) as the function takes, and then makes the
  `rt_sigreturn` system call with the stack pointer at the frame. It asks
  again until there is none.
- No restorer and no trampoline in the C library are involved.
- Linux/Wasm delivers signals the same way, from its host
  ([`signal.c`](https://github.com/joelseverin/linux/blob/wasm-7.0/arch/wasm/kernel/signal.c)).

**Designed, not built:** a signal for a program that loops without making
a system call. It comes with the interrupt for such a program
([kernel-port.md](kernel-port.md#an-interrupt-for-a-program-that-makes-no-system-call)):
a call put on top of the program's process enters the kernel, and its way
out is the same path as the return from a system call.

## vfork, clone and execve

Design only.

- There is no `fork`: without an MMU a process cannot be copied. How it
  could be provided all the same is proposed in
  [decision 0018](../decisions/0018-fork-without-an-mmu.md).
- **`vfork`** (`clone` with `CLONE_VM | CLONE_VFORK`). The child shares the
  parent's memory, stack and instance, and the parent waits until the child
  calls `execve` or exits; the kernel does the waiting. What the child
  needs of its own is the chain of calls it is in. On this machine that is
  a chain of contexts, and it can be copied: the child's process starts
  with a copy of the parent's chain from the `fn___pharo_syscall` method
  downwards, in which the system call returns 0. A child that returns from
  the function that called `vfork` does not damage a return address, because
  those are not in the shared memory. It is still not allowed, as on every
  Linux: what the child calls next uses the stack again and overwrites the
  variables that the frames it left keep in memory. Tried on a stand-in for
  the kernel, the parent found the variable of all 11 frames changed
  ([experiments/fork-copy](../../experiments/fork-copy), case `chain 10 4`).
  The parent's stack pointer is put back when its system call returns.
- **A new thread** (`clone` with `CLONE_VM` and a new stack) does not copy
  the chain. It is a new instance of the same class with the new stack
  pointer, and it starts in a function of the C library, as Linux/Wasm does.
- **`execve`** in a child or anywhere else: step 6 above drops the chain.
- A copied chain runs, in the parent and in the child, also when the JIT
  compiled its methods: tried on a stand-in for the kernel, up to 1,001
  calls deep ([experiments/fork-copy](../../experiments/fork-copy)). The
  copy has to take more than the contexts along; what, is in
  [decision 0018](../decisions/0018-fork-without-an-mmu.md#what-was-tried).

## What the kernel asks of the image for this

Added to the services in
[kernel-port.md](kernel-port.md#what-the-kernel-asks-of-pharo).

| Service | In the image |
|---|---|
| `pharo_host_exec_probe(head, len)` | Can a file that starts like this be loaded? Looks at the first four bytes |
| `pharo_host_exec_load(file, size, info)` | Find or make the program's class; answer a handle, and the size and alignment of its variables |
| `pharo_host_exec_place(handle, address)` | Write the variables' initial contents at the address the kernel allocated |
| `pharo_host_enter_user(handle, sp)` | Drop what the task was running, make an instance, call `_start`. Does not return |

And three C functions of the kernel that the image calls: `pharo_syscall`,
`pharo_signal_frame`, and `pharo_user_returned` (`_start` came back). A
fourth, `pharo_ret_to_user`, is called inside the kernel: it is the way to
user code for a task that did not come through a system call.

## Open

- The executable kind of the method file, and code that does not depend on
  where the variables are
  ([0017](../decisions/0017-executables-are-loaded-by-the-image.md)).
- `setjmp` and `longjmp` for user programs (a shell needs them): return to a
  remembered context ([translation.md](translation.md#the-hard-parts-of-c)).
- How much stack a program gets, and whether the limit follows
  `RLIMIT_STACK`.
- Input from the console. `/dev/console` is a terminal that writes; a read
  from it waits for ever.
- Dropping a handle when `execve` fails after the image has loaded the
  file, and ending only the process when a function that could not be
  translated is called.
