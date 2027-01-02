# User space: what a program and the kernel agree on

The contract between a user program and the kernel on this machine: how a
system call is made, where a program's memory is, how a program starts and
ends, and how `fork`, `vfork`, `execve` and signals work.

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

Programs with a C library run too: musl, built as bitcode with a
port to this machine. The small init becomes `/tests`
([tools/user/tests.c](../../tools/user/tests.c)), which starts each program
of [tools/user](../../tools/user) as a child with `vfork` and `execve` and
waits for it: `printf`, signal handlers, `setjmp` and `longjmp`, `vfork`
and `posix_spawn`, `fork`, programs that fail and end alone, an alarm that
ends a loop without system calls, a line read from the console. Then it
starts a script for the shell of busybox, two scripts for busybox's `ash`,
one in which every line forks and one in which programs fail, and the
first shell on the console:

```
hello from /hello: printf works, 0 arguments, 40 + 2 = 42
tests: /hello exited with 0
...
shell: hello from a script that /bin/sh runs
1             5             devices       loadavg       thread-self
10            6             driver        maps          timer_list
...
shell: done
tests: /shell exited with 0
forks: hello from a script that /bin/ash runs
forks: a subshell has child
forks: and the shell still has parent
...
forks: 200 of 200 children exited with 0
forks: done
tests: /forks exited with 0
...
/ # typed at the prompt
...
tests: 14 programs, 0 failed
```

The same programs run without a kernel against a stand-in that answers a
few system calls ([tools/user](../../tools/user)), which is how a program is
tried quickly; it has no signals and no second process or thread.
The choice of executable format and its reasons are in
[decision 0017](../decisions/0017-executables-are-loaded-by-the-image.md).

## The picture

| Linux | In the image |
|---|---|
| A program (its text) | A class; the program's C functions are its methods. A subclass of `LPUserProgram`. One class for a file, however many processes run it |
| A thread of a process | An instance of that class. It holds its own stack pointer, the memory of its process, and the base of the process's variables |
| The kernel | One object, the kernel machine. Its methods are the kernel's C functions |
| A system call | A message from the instance to the kernel object |
| The memory of a process | A `ByteArray` of its own (`LPUserMemory`) |
| The memory of the kernel | Another `ByteArray`, which no program can reach |

Code is not in memory, so a program's "text segment" has no address. What
a process's memory holds is its stack, its variables and what it maps.

The methods of a program hold no address of its variables. Where a C
function names a variable, its method adds the base of the process, an
instance variable, to the address the variable was laid out at
([0021](../decisions/0021-programs-as-method-files.md)). That is what lets
one class serve every process of a program: a shell and the three
commands it has started are four instances of the class of busybox. Since
every process has a memory of its own, the kernel puts the variables of a
program at the same address in each, and the base is the same number in
all of them; the stand-in kernels of the tests still place programs side
by side in one memory. Pointers the program computes are plain
addresses, and function pointers are numbers in the program's own table.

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

That bitcode is an executable where the image holds the translator, which
translates it the first time the kernel starts it. For an image that only
runs, [`tools/user/method-files.sh`](../../tools/user/method-files.sh)
translates it ahead of time and writes a method file of the same name: the
program as finished methods, with the room its variables need and the list
of the words in them that hold addresses
([images.md](images.md#the-method-file)). The kernel does not tell the two
apart; the image does, by the first four bytes.

## The C library

musl, with a port that has no assembly (`arch/pharo` in the `pharo` branch
of [musl-pharo](https://github.com/linux-pharo/musl-pharo)). It is built as bitcode: every object, `crt1.o` and `libc.a`
([tools/user/musl.sh](../../tools/user/musl.sh)).

- What a program leaves to the machine is the port's whole contact with
  it: `__pharo_syscall` for system calls, `__pharo_get_tp` and
  `__pharo_set_tp` for the thread pointer, `__pharo_syscall_cp` for system
  calls that are cancellation points ([below](#threads)), `__pharo_setjmp` and
  `__pharo_longjmp` (below), and `memcpy`, `memmove` and
  `memset`, which the machine does in blocks, for programs as for the
  kernel ([kernel-port.md](kernel-port.md#copying-memory)). A file of the
  same name in `src/string/pharo` that defines nothing keeps musl's own
  versions out of `libc.a`.
- `_start` is C. It finds `argc` at its argument and calls
  `__libc_start_main` as on any machine.
- **`main`.** A function can only be called with the arguments it has, so
  `main` cannot be called with (argc, argv, envp) whatever it takes. The
  compiler helps: for this triple it names a `main` that takes (argc, argv)
  `__main_argc_argv`. `crt1` calls that name, and the library has a weak
  one that calls a `main` without parameters. A `main` with three
  parameters is not covered.
- **Constructors and destructors** run as on any machine. The compiler leaves
  them in two lists of the bitcode, which the translator turns into the
  tables between `__init_array_start` and `__init_array_end`, and
  `__fini_array_start` and `__fini_array_end`, where the library looks.
- Types follow the compiler for the borrowed triple: `size_t` is `unsigned
  long`, `long double` has 128 bits. Structures the kernel reads follow the
  kernel's generic 32-bit interface, as on 32-bit RISC-V.
- Atomic operations are the compiler's, which the translator makes a load
  and a store. There is one processor, and a thread is
  taken off it only at a call or a backward jump.
- A crash on purpose (`a_crash`, behind `abort` and failed checks) asks the
  kernel for `SIGSEGV`: address 0 is ordinary memory for a program here, and
  writing to it stops nothing.
- **Joining.** [tools/user/link.py](../../tools/user/link.py) takes the
  program's files, `crt1.o` and the members of `libc.a` that a static link
  would take, joins them with `llvm-link`, makes everything but `_start`
  local and drops what nothing reaches. `hello` takes 37 of the 1,350
  members and has 50 functions. Taking the whole library would be wrong and
  not only large: a member nobody needs can define strongly what a needed
  one defines weakly.
- **Floating point** of `float` and `double` is computed as the processor
  computes it ([translation.md](translation.md#floating-point)). The library
  and the programs are compiled with a `long double` that is a `double`, so
  `printf` formats fractions, `strtod` reads them and `libm` is the library's
  own.
- **`setjmp` and `longjmp`** are C. A function's state is a context in
  the image, not bytes in memory, so there is nothing to save in the
  buffer. `setjmp`, `_setjmp` and `sigsetjmp` call `__pharo_setjmp(env)`,
  and the image remembers the function that called them: where it stood,
  and what its temporaries and its stack held. `longjmp` calls
  `__pharo_longjmp(env, value)`: that function gets all of it back, the
  calls made since are dropped, and it goes on as if its call had returned
  the value. Variables whose address is taken are in memory and keep what
  they hold now, as on every machine. The image finds the function by how
  far it is from the bottom of the program's calls, so a child of `vfork`,
  which runs in a copy of the calls, finds its own. The buffer holds only
  the flag and the signal mask of `sigsetjmp`, which `longjmp` puts back.
- **`vfork`** is the `clone` system call from C (below). `__clone` starts a
  child on a stack of its own: a thread, or the child of `posix_spawn`.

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

- Every process has a memory of its own: a `ByteArray` in the image,
  apart from the kernel's linear memory and from every other process's
  ([decision 0025](../decisions/0025-a-memory-of-its-own-for-every-process.md)).
  An address of a program is an offset into the memory of its process, so
  all processes see the same addresses, and nothing outside of that
  memory can be reached. There is still no MMU: no pages, no protection
  inside a process, no copy-on-write. A program's own load or store
  outside of its memory ends the process with `SIGSEGV`
  ([below](#errors-in-a-programs-code)).
- The kernel reaches a process's memory only through its accessors for
  user memory (`copy_from_user`, `put_user` and the others), which are
  calls to the image here. A bad address makes a system call answer
  `EFAULT`, a null pointer too; it cannot reach the kernel's memory.
- From address 0: one page that stays unused, the stack, the program's
  variables, initialized or not, and then what the program maps. The
  memory is as large as what is in it and grows when the program maps
  more; it goes with the process.
- `mmap` gives anonymous memory of the process's own, or a copy of a
  part of a file. `MAP_SHARED` and `MAP_FIXED` are refused, and `mremap`
  answers `ENOMEM`, which a C library answers by allocating anew.
- The stack holds only objects whose address is taken; everything else is
  in method temporaries, and call frames are contexts. 64 KiB plus the
  size of the arguments is allocated. It does not grow.
- The break never moves (`brk` answers the same address), so a C library
  allocates with `mmap`.
- A pointer to a function is a number in the table of the program that
  defined it. The kernel stores such a number (a signal handler) and hands
  it back, and never calls it. Numbers start at 2 in a user program: 0 and
  1 are `SIG_DFL` and `SIG_IGN`.

## Starting a program

What `execve` does, in `arch/pharo/kernel/binfmt.c` and the image:

0. A file that was started before is not read again. The loader describes
   it in a few numbers (`pharo_host_exec_known`), and when the image knows
   them it answers as in step 2; step 3 is next.
   [Below](#a-file-that-was-started-before) is why that never starts an
   old program.
1. The loader shows the first 256 bytes of the file to the image
   (`pharo_host_exec_probe`). The image answers whether it can load a file
   that starts like this. If not, `execve` goes on to the next format.
2. The loader reads the whole file and hands it over
   (`pharo_host_exec_load`). The image makes the program's class, unless
   it has seen the same bytes before: it loads a method file, or translates
   bitcode. It answers a handle, and the size and alignment of the
   program's variables. The handle names this loading,
   not the file: loading the same file again gives another one. When the
   numbers of step 0 will do for this file, the loader has the image
   remember them (`pharo_host_exec_remember`).
3. The old program is given up (`begin_new_exec`). From here on a failure
   kills the process.
4. The loader allocates the variables and the stack, and tells the image
   where the variables are (`pharo_host_exec_place`). The image writes the
   variables' initial contents there and adds the address to the words in
   them that hold addresses of variables, which the class lists. Nothing
   is translated or loaded for an address that is new.
5. The loader writes the arguments to the top of the stack and records the
   handle and the stack pointer (`start_thread`).
6. On the way out of the system call, the kernel asks the image to enter
   the program (`pharo_host_enter_user`). The image forgets the handle,
   drops everything the task was running, makes an instance of the class
   with that stack pointer and the base of the variables, and calls
   `_start`.

In the image this is `LPProgramLoader` and an extension of
`LPKernelMachine` ([src/LinuxPharo-User](../../src/LinuxPharo-User)). When
`execve` fails between steps 2 and 6, the handle stays in the image; nothing
tells the image to drop it yet.

The first program, `/init`, is started by a kernel thread, not by a system
call; the thread's function returns and the same step 6 follows.

### A file that was started before

Reading a file means a copy of all of it into the kernel's memory, a copy
of that for the image, and a hash and a comparison of all its bytes, for a
program that takes two milliseconds from start to end. So the image also
keeps the program by what the kernel knows of the file: the numbers of the
device and the inode, the size, the ctime, and how far the clock is from
the monotonic one.

What must not happen is that a file with other contents has the same
numbers. It cannot:

- Every write, truncation and creation sets the ctime to the time of that
  moment, and no program can set a ctime, only the other two times.
- A file is not remembered while its ctime is the present. The clock of
  the file times moves once per tick, so a file that was written in this
  very tick could be written again and keep its ctime. It is read, and
  remembered when it is started again later.
- While a file is being started nobody has it open for writing, and a
  running program cannot be opened for writing (`ETXTBSY`). No program can
  map a file shared.
- So whatever is written later gets a later ctime. That includes a new
  file that gets the number of an inode that is gone, and a new file
  system that gets the number of a device that is gone.
- Setting the clock back would break this. It changes the distance to the
  monotonic clock, and then no file is known any more.

This holds for file systems that live in memory, ramfs and tmpfs; without
an MMU the kernel serves both names with ramfs. A disk can bring old times
with it, so a file on any other file system is read every time. The
numbers belong to one kernel, so the machine keeps them and not the
loader, which several machines can share.
[replace.c](../../tools/user/replace.c) tries all of it in every boot.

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

A function of the program that could not be translated ends the process
when it is called, with `SIGILL` and a line in the log that names the
function ([below](#errors-in-a-programs-code)).

## The thread pointer

A C library keeps one pointer per thread. Two more functions that a program
declares and does not define read and write it; it is a variable of the
instance:

```c
unsigned long __pharo_get_tp(void);
void __pharo_set_tp(unsigned long tp);
```

The thread's own variables (`_Thread_local`) lie right below that address,
at distances the translator knows
([translation.md](translation.md#thread-local-variables)).

## Threads

POSIX threads are the C library's, unchanged but for what follows. Why it is
done this way is in
[decision 0028](../decisions/0028-a-thread-is-another-instance.md).

- **Create.** `clone` with a stack for the child. The kernel asks the image
  for a task (`pharo_host_task_thread`), and the image makes another instance
  of the program's class in the memory of the process. On its way to user
  code the task calls the function whose number is the first word at the
  stack pointer, with the stack pointer as the argument. `CLONE_SETTLS` sets
  the thread pointer of the new instance.
- **Take turns.** One thread runs at a time. The kernel's timer interrupt
  reaches a thread in its own code
  ([below](#signals)), and the kernel decides who goes on, 100 times a second
  when several want to run.
- **Wait.** `futex` of the kernel. Futexes of two processes never meet, even
  at the same address and without `FUTEX_PRIVATE_FLAG`, because processes
  share no memory.
- **Cancel.** A system call that is a cancellation point goes through

  ```c
  long __pharo_syscall_cp(volatile int *state, long nr, long a0, ... long a5);
  ```

  The word is 1 while the call may be made. The handler of the cancellation
  signal writes another value, and the call then ends with `EINTR` and is not
  made, or not made again. Once the kernel has given a result that stands,
  the machine writes 0, before any handler runs. Everything else is as in
  `__pharo_syscall`.
- **End.** `exit` ends the thread, `exit_group`, `execve` and a fatal signal
  all of them, by the kernel's ordinary ways. `fork` in a thread gives a
  child with that thread alone.

**Run**, with the same output as outside
([threads.c](../../tools/user/threads.c)): create and join; a mutex that two
threads want 10,000 times each; a condition variable, and a wait for one that
times out; thread-local variables and keys; 100 detached threads; `malloc`
and `printf` in four threads; a reader-writer lock; signals and `setjmp` in
two threads; cancellation in `read`, in a wait for a condition and in a loop;
`fork` from a thread; the end of a process with three threads. Of 29 tests of
musl's libc-test for threads and processes 26 pass, and pigz with three
threads writes the bytes it writes outside
([checks/threads](../../checks/threads/README.md)).

**Not there:** a guard page below a thread's stack; mutexes and semaphores
shared between processes, as no memory is.

## Signals

- The kernel cannot make user code continue somewhere else. When a handler
  has to run, the kernel writes a frame to the user stack (the handler's
  number, the signal number, `siginfo`, `ucontext`) and remembers its
  address in `pt_regs` (`arch/pharo/kernel/signal.c`).
- After every system call, the `LPUserProgram` method asks the kernel for
  such a frame (`pharo_signal_frame`). If there is one, it calls the handler
  as an ordinary function on top of what was running, with as many of
  (signal, info, context) as the function takes, and then makes the
  `rt_sigreturn` system call with the stack pointer at the frame. It asks
  again until there is none.
- No restorer and no trampoline in the C library are involved.
- Linux/Wasm delivers signals the same way, from its host
  ([`signal.c`](https://github.com/joelseverin/linux/blob/wasm-7.0/arch/wasm/kernel/signal.c)).

**A program that makes no system call** gets its signals with the interrupt
that reaches it
([kernel-port.md](kernel-port.md#an-interrupt-for-a-program-that-makes-no-system-call)).
The program tells the kernel machine when its own code runs and when the
kernel's does (`userCode:`: set before `_start`, when a system call is
back and before a handler; cleared before the kernel is called). While it
is set and an interrupt is pending, the machine sends the program
`interruptedInUserCode` on top of whatever it is doing. That calls
`pharo_user_interrupt(sp)`, the interrupt entry from user mode: the kernel
takes the interrupt, may let another task run, and sets up signal frames
on the way out, which the program then runs as after a system call.

**Run** ([signals.c](../../tools/user/signals.c),
[alarm.c](../../tools/user/alarm.c)): a handler with one argument and one
with three, a signal that waits while it is blocked, a handler inside a
handler, `pause` and `ppoll` ended by a signal, a `read` that goes on after
the handler, a jump out of a handler with `siglongjmp`, and a loop without
system calls that an alarm ends.

## Errors in a program's code

There is no trap. What a processor would stop at is an error that the image
signals in the task's process:

| What the program does | What fails | The signal |
|---|---|---|
| Loads, stores or copies outside of its memory, or uses up its stack | The `ByteArray`'s accessor | `SIGSEGV`, `si_addr` is the address |
| Calls a function pointer that names no function | The look into the table of functions | `SIGSEGV`, `si_addr` is the pointer |
| Divides by zero | The division | `SIGFPE` |
| Gets to a place declared unreachable (`__builtin_trap`), calls a function that is not defined or takes other arguments, gets to an instruction that was not translated | The send | `SIGILL` |

Nothing is checked in advance, so a program that does none of it pays
nothing. The way from the error to the signal:

1. Nothing in the program handles the error, so it arrives at the bottom of
   the task's process, still on top of the calls that led to it
   (`LPMachine>>errorIn:is:`). When the task ran the kernel's code, the
   machine stops there. The mark that tells user code from the kernel's is
   the one that interrupts need (`userCode:`, above).
2. `LPUserProgram>>failedInUserCode:` looks for the function of the program
   on top of the chain and what it had sent, drops everything above the
   function, and calls `pharo_user_fault(sp, what, address)`.
3. The kernel enters as for an interrupt from user mode, prints a line when
   the program has no handler, and sends the signal with
   `force_sig_fault()`, which also sees to a program that blocks or ignores
   it. Without a handler the process ends inside of this call.
4. With one, the kernel has written a frame, and the handler runs as after a
   system call. `siglongjmp` works, as no part of the image's error handling
   is left on the chain. When the handler returns, the send that failed is
   made again, in the memory as it is now, and its value goes to the
   function.

What [faults.sh](../../tools/user/faults.sh) prints for `/fault write` and
the `echo` after it: a line of the kernel's, one of the shell's, one of the
script's.

```
fault[481]: segfault at 7ffffff0 in write_there
Segmentation fault
faults: write ended with 139
```

**Not noticed:** a wrong address inside of the process's own memory. The page
at 0 is the important case: a program that reads through a null pointer
gets a zero, and one that writes through it goes on. **Not ended:** a
recursion without end whose functions keep nothing on the C stack: its calls
are objects of the image, and this machine sets no limit to them (read, not
tried).

**Run** ([fault.c](../../tools/user/fault.c),
[faults.sh](../../tools/user/faults.sh)): each of the table in a child while
another process goes on, a handler that leaves 100 times, one that maps the
memory, one that fails itself, one that does not exist, a blocked and an
ignored signal, system calls with such an address, and the shell's exit
status.

## vfork, clone and execve

- **`fork`** (`clone` without `CLONE_VM`). The child gets a copy of the
  parent's memory, in a `ByteArray` of its own, a copy of the program's
  instance, and a copy of the chain of calls it is in, in which whatever
  belonged to the parent's instance belongs to the child's
  (`pharo_host_task_fork`). Both go on from the system call, the child
  with 0. Everything is copied at once, so a `fork` costs in proportion
  to the memory of the process: about half a millisecond for each MiB
  ([measurements](../measurements.md#a-memory-of-its-own-for-every-process)).
  The memory of a process that has ended is kept for the next child, so
  that a `fork` allocates nothing. How this form was chosen over
  exchanging one memory is in
  [decision 0025](../decisions/0025-a-memory-of-its-own-for-every-process.md).
- **`vfork`** (`clone` with `CLONE_VM | CLONE_VFORK`). Nothing is copied
  but the chain of calls: the child shares the parent's memory, stack and
  instance, and the parent waits until the child
  calls `execve` or exits; the kernel does the waiting. What the child
  needs of its own is the chain of calls it is in. On this machine that is
  a chain of contexts, and it is copied: `copy_thread()` asks the image
  (`pharo_host_task_clone`), which copies the program's contexts from the
  method that passed the system call on down to the one that called
  `_start`. When the child's task first runs, it calls the kernel's entry
  for it (the way out of the system call), and the copy goes on with 0 as
  the result of its `clone`. The parent's stack pointer is put back when
  its system call returns.
- The child may return from the function that called `vfork`, which no
  other Linux allows: return addresses are not in the shared memory. What
  it must not do there is change what the parent still needs in memory:
  variables whose address is taken are on the stack both use, and a
  function the child calls after returning overwrites them.
- **`posix_spawn`** uses the C library's `__clone` with the same flags and a
  stack for the child, so the child starts as a thread does
  ([above](#threads)), in the parent's memory and while the parent waits.
- **`execve`** in a child or anywhere else: step 6 above drops the chain.
- **A child with a stack of its own** (`clone` with a stack, as for every
  thread) gets no copy of the chain
  ([above](#threads)). `clone` with `CLONE_VM` and neither a stack nor
  `CLONE_VFORK` is refused: two would use one stack at the same time.
- The copy is taken while the JIT has compiled the frames; the VM turns
  them into contexts when they are copied. That it works is what
  [spawn.c](../../tools/user/spawn.c) and every command of the shell show.

## What the kernel asks of the image for this

Added to the services in
[kernel-port.md](kernel-port.md#what-the-kernel-asks-of-pharo).

| Service | In the image |
|---|---|
| `pharo_host_exec_probe(head, len)` | Can a file that starts like this be loaded? Looks at the first four bytes |
| `pharo_host_exec_load(file, size, info)` | Find or make the program's class; answer a handle, and the size and alignment of its variables |
| `pharo_host_exec_known(file, info)` | What `pharo_host_exec_load` would answer, for a file that was remembered; 0 for any other. `file` is a few numbers (`struct pharo_exec_file`) |
| `pharo_host_exec_remember(handle, file)` | The program loaded under this handle is the one in that file |
| `pharo_host_exec_place(handle, address)` | Write the variables' initial contents at the address the kernel chose in the process's memory, and adjust the addresses in them |
| `pharo_host_enter_user(handle, sp)` | Drop what the task was running, make an instance, call `_start`. Does not return |
| `pharo_host_task_clone(entry, arg, stack_top)` | A task with a copy of the calls the running program is in. When first run it calls `entry(arg)`, and the copy goes on with the answer as the result of its system call |
| `pharo_host_task_fork(entry, arg, stack_top, user)` | The same for the child of `fork`: the copy of the calls belongs to a copy of the program's instance, which runs in the memory `user` |
| `pharo_host_task_thread(entry, arg, stack_top, user, sp)` | A task with a new instance of the program, in the memory `user`. When first run it calls `entry(arg)` and then the program's function that the word at `sp` names |
| `pharo_host_task_tls(handle, tp)` | The thread pointer of a task made by one of the last two |
| `pharo_host_user_create(size)`, `pharo_host_user_copy(handle)`, `pharo_host_user_free(handle)` | A memory of zeros for a process that starts a program, a copy of one for the child of `fork`, and the end of one. A handle names a memory; the image may refuse with `ENOMEM` |
| `pharo_host_user_switch(handle)` | The running task uses this memory from now on; the calls below mean it |
| `pharo_host_user_read(to, from, n)`, `pharo_host_user_write(to, from, n)`, `pharo_host_user_clear(to, n)` | Bytes between the kernel's memory and the program's, or zeros; the answer is the bytes that were not moved, none or all |
| `pharo_host_user_string(to, from, count)`, `pharo_host_user_strnlen(from, count)` | A string from the program's memory, and its length |
| `pharo_host_fault_function(buf, size)` | The name of the C function the running program failed in, for the line in the log |
| `pharo_host_user_map(len)`, `pharo_host_user_unmap(address, len)` | More memory for the running process, and a range given back |

And five C functions of the kernel that the image calls: `pharo_syscall`,
`pharo_signal_frame`, `pharo_user_interrupt` (an interrupt for a task that
runs user code), `pharo_user_fault` (an error in its code) and
`pharo_user_returned` (`_start` came back). A sixth,
`pharo_ret_to_user`, is called inside the kernel: it is the way to
user code for a task that did not come through a system call.

## Open

- When the class of a program is dropped. The image keeps one for every
  file it has loaded, by the file's bytes, and compares the whole file at
  every `execve`
  ([0017](../decisions/0017-executables-are-loaded-by-the-image.md)).
- What `__pharo_setjmp` remembered is kept until the same buffer is used
  again; a program that fills ever new buffers makes the list grow.
- How much stack a program gets, and whether the limit follows
  `RLIMIT_STACK`.
- Dropping a handle when `execve` fails after the image has loaded the
  file.
- A null pointer that the program itself uses, and a limit for a recursion
  that keeps nothing in memory ([above](#errors-in-a-programs-code)).
