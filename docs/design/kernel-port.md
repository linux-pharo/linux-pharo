# The kernel side: arch/pharo

What the port inside the kernel tree consists of: its configuration, its
files, the services it asks of Pharo, and how interrupts, tasks, memory, time
and user space are meant to work.

**Built** (2027-01-01), on the branch `pharo-7.4` of the kernel fork: the
configuration, the build to bitcode, `setup_arch`, the table of sections,
tasks, interrupts, the clock and the timer, stopping, the initramfs and the
console as a terminal. The kernel runs through its initcalls, unpacks the
initramfs that the image hands over, opens `/dev/console`, starts `/init`
and runs programs up to a shell. What exists, and where it differs from the
design, is in [As built](#as-built); the system call entry, signals and the
loader of executables are in [user-space.md](user-space.md). The sections
before As built are the design. Where the two differ, As built is right. The
design took many things from two existing ports. Those ports are LKL
([arch/lkl](https://github.com/lkl/linux/tree/master/arch/lkl)) and
Linux/Wasm
([arch/wasm](https://github.com/joelseverin/linux/tree/wasm-7.0/arch/wasm));
what was read of them, and what was not, is in
[prior-art.md](prior-art.md).

## Shape

- One CPU, no MMU, no preemption, no modules. These are LKL's choices too
  (its
  [`Kconfig`](https://github.com/lkl/linux/blob/master/arch/lkl/Kconfig) has
  `depends on !SMP` and `select NO_PREEMPT`).
- The kernel's C is compiled by clang to bitcode and translated to methods
  ([translation.md](translation.md)).
- Services that `arch/pharo` needs from the host are declared as external C
  functions without a body. The translator turns a call to one into a send
  to a method of the Pharo side. This plays the role of LKL's table of host
  operations (`lkl_host_operations`), without function pointers.
- To boot, a method in the image hands the command line to an instance of
  the kernel class and calls its entry method. The saved image is the
  `vmlinux`; `pharo vmlinux.image` starts it.

## Configuration

| Choice | Reason | Seen in |
|---|---|---|
| `MMU` off, `FLATMEM` | One linear memory is the physical memory | LKL, Linux/Wasm |
| `SMP` off | The VM runs Smalltalk on one thread | LKL |
| `ARCH_NO_PREEMPT` | Tasks change only at defined points inside the kernel | Linux/Wasm, LKL |
| Its own `asm/uaccess.h`; `ARCH_HAS_STRNCPY_FROM_USER`, `ARCH_HAS_STRNLEN_USER` | Every process has a memory of its own, outside of the kernel's; access to it is a call to the image ([0025](../decisions/0025-a-memory-of-its-own-for-every-process.md)). LKL, Linux/Wasm and User Mode Linux without an MMU select `UACCESS_MEMCPY` instead: one memory, access is a copy | s390, sparc64 and parisc, which select `ALTERNATE_USER_ADDRESS_SPACE` |
| `GENERIC_ATOMIC64`, asm-generic atomics | Masking interrupts around a read and a write is enough | LKL |
| `GENERIC_ENTRY` | Leave system call entry and exit, and the work before returning to user space (signals, rescheduling), to generic code | Linux/Wasm |
| `NO_HZ_IDLE` | Let the VM sleep when there is nothing to do | LKL |
| `MODULES` off | Adding code to a running image is a question for later | |
| 32-bit | Addresses and `long` always fit a SmallInteger | [machine.md](machine.md#integers) |

## Files

A minimal list. Headers that asm-generic provides are taken from there
(`generic-y` in `include/asm/Kbuild`).

| File | Purpose | Asks Pharo for | Model |
|---|---|---|---|
| `Kconfig`, `Makefile`, `configs/pharo_defconfig` | The configuration above; compiler flags (the borrowed triple, emit bitcode). A line in the kernel's table of clang targets is needed too | | Linux/Wasm `Makefile` |
| `kernel/setup.c` | Entry (take the command line, call `start_kernel`), `setup_arch` | Called by the boot method | LKL `setup.c` |
| `mm/init.c` | Hand free linear memory to memblock, `mem_init`, the zero page | Size of memory | LKL `mm/bootmem.c` |
| `kernel/process.c` | `copy_thread`, `__switch_to`, `arch_cpu_idle`, `start_thread` | Create, switch, end a task; sleep | LKL `threads.c` |
| `kernel/irq.c`, `include/asm/irqflags.h` | The interrupt-disable flag, replaying pending interrupts, `init_IRQ` | Read the pending flags | LKL `irq.c` |
| `kernel/time.c` | Clocksource, clockevent, boot time | Read the clock, arm the timer | LKL `time.c` |
| `kernel/console.c` | Early console and console | Write characters | LKL `console.c` |
| `kernel/syscall_table.c`, entry | The system call table and an entry that is called as a function | User code calls it with a send | LKL `syscalls.c`, Linux/Wasm `syscall_table.c` |
| `kernel/signal.c` | Call handlers before returning to user space | | Linux/Wasm `signal.c` |
| `kernel/reboot.c`, panic hook | Halt, restart, report a panic | Stop the image, raise an exception | Linux/Wasm `reboot.c` |
| Section order table | The order of the initcall and other sections and their boundary symbols, in a form the translator reads; it replaces the linker script | Read by the translator at layout | Linux/Wasm `vmlinux.lds.S` |
| `kernel/asm-offsets.c` | Structure offsets | | Every architecture |
| `include/asm/` headers of our own | `thread_info.h`, `processor.h`, `ptrace.h`, `page.h`, `pgtable.h` (empty no-MMU definitions), `elf.h`, `syscall.h`, `current.h` | | LKL and Linux/Wasm |
| `include/uapi/asm/` | System call numbers (the asm-generic table), the signal frame | | Linux/Wasm |
| `lib/` | Delay loop, arithmetic helpers that clang calls | | Linux/Wasm `lib/delay.c`, `lib/multi3.c` |
| Executable loader (working name `fs/binfmt_pharo.c`), console and block drivers | See "User space" and "Console and block device" | Load an executable; read and write | Linux/Wasm `binfmt_wasm.c` |

## What the kernel asks of Pharo

The complete list of host services, chosen from LKL's host operations.

| Service | On the Pharo side |
|---|---|
| Write characters (address, length) | Read them from linear memory, write to `Stdio stdout` |
| Report a panic | Raise an exception (the debugger opens) or quit the image |
| Read the clock | Primitive 240 |
| Arm the timer (nanoseconds from now) | The interrupt process waits on a `Delay` |
| Create a task (function number, argument) | A new `Process` and `Semaphore` |
| Switch tasks (previous, next) | Signal the next task's semaphore, wait on our own; swap the in-memory stack pointer |
| End a task | Terminate the `Process` |
| Idle | Wait on a semaphore until an interrupt flag is set |
| Read pending interrupts | Read a receiver variable; no process switch |
| Size of memory | The size of the `ByteArray` |
| Read, write a block | `File` |
| Load an executable (address, length) | The loader builds methods from a method file and places its globals in the memory of the process |
| Halt, restart | Save the image and quit; start again |

## Delivering interrupts

Three designs.

1. **A high-priority process runs the handler directly.** When the timer
   fires, that process preempts the running task and calls the kernel's
   handler method. Closest to a real interrupt. While the interrupt-disable
   flag is set, it only records the interrupt. Before calling, it must switch
   the in-memory stack to an interrupt stack, because the preempted task may
   be in the middle of moving its stack pointer.
2. **Set a flag; the kernel picks it up at defined points.** The
   high-priority process only sets a flag in a receiver variable and signals
   the idle semaphore. The kernel looks at the flag where interrupts are
   enabled (`arch_local_irq_restore`, `arch_local_irq_enable`), where it
   idles and where it returns to user space, and runs the handler as an
   ordinary call. This is how LKL's `irq.c` works.
3. **The VM calls a fixed method.** At the VM's own event checks (backward
   jumps and method entry), if an interrupt is pending and enabled, the VM
   calls the handler method on top of the running task. The enabled state
   lives in the VM. This is the shape of an interrupt on a real machine, and
   it needs a VM change ([vm-changes.md](vm-changes.md#candidates)).

Plan: start with 2, add 3. With 2, only one process ever touches kernel
state, no stack switch is needed, and it works on a released VM. What it
lacks is a way to stop a user loop that never makes a system call; the
translator covers that by inserting a few "test the flag" instructions at the
backward jumps of user code. A timer interrupt then arrives slightly late,
but time itself does not drift, because the clock is read directly.

If measurements show interrupts arriving too late during long kernel loops,
the same instructions go into the backward jumps of kernel code. If that is
still not enough, switch to design 1.

For a user loop the choice is a fourth way, which needs no inserted
instructions:
[An interrupt for a program that makes no system call](#an-interrupt-for-a-program-that-makes-no-system-call).

## Tasks and switching

- One task is one `Process` and one `Semaphore`. `__switch_to` calls the
  "switch tasks" service. Exactly one task process is runnable; the others
  wait on their semaphores.
- A new task's process first waits on its semaphore. When woken, it calls
  `schedule_tail` and then the task's function. LKL's `thread_bootstrap` does
  the same.
- A task's C call stack is its process's context chain. Its in-memory stack
  (for locals whose address is taken) is allocated by the kernel per task,
  and its top is swapped at every switch.
- Task processes run at a priority reserved for them
  ([machine.md](machine.md#scheduling-and-interrupts)).

## Memory

- At boot, one `ByteArray` is allocated (64 MiB unless `LINUX_PHARO_MEMORY`
  says otherwise). The data sections of the kernel are copied into it and
  the rest is given to memblock. It is not pinned: the garbage collector may
  move it.
- The lowest 64 KiB hold no variable. Linux/Wasm starts its kernel at 0x10000
  as well, so that no variable has an address near NULL. A read there is
  still inside the `ByteArray` and is not noticed.
- Pages are 4 KiB. Without an MMU, the kernel's own `mmap` follows the
  no-MMU rules
  ([nommu-mmap.rst](https://github.com/torvalds/linux/blob/master/Documentation/admin-guide/mm/nommu-mmap.rst)).
- That memory is the kernel's alone. The memory of a user program is
  another `ByteArray`, one for each process, which the image keeps and
  the kernel names by a handle in the address space's context
  (`asm/mmu.h`). The kernel tells the image which one the running task
  uses (`switch_mm()`), reads and writes it through `asm/uaccess.h`, and
  answers a program's `mmap` and `munmap` by asking the image
  (`mm/user.c`) ([user-space.md](user-space.md#memory)).

## Clock

- The clocksource is the "read the clock" service, in microseconds.
- The clockevent is one-shot. `set_next_event` calls "arm the timer", and the
  interrupt process sets the timer flag when it fires.

## Console and block device

- Console output needs only "write characters", and that is enough up to the
  first `printk`. For input, a process waits on Pharo's standard input,
  takes characters and sets an interrupt flag. Waiting for a terminal does
  not block the VM; a pipe does ([below](#input-on-the-console)).
- There is no block device for a disk. The plan is a small driver that calls
  "read, write a block" synchronously. LKL instead serves virtio devices from
  the host side.

## System calls and signals

- User code calls a system call as an external function. The translator
  turns it into a send to the kernel's entry method. No trap instruction is
  needed. LKL enters the same way, through a function (`lkl_syscall`). How
  Linux/Wasm enters was not read.
- On entry the in-memory stack is switched to the task's kernel stack, and
  switched back on exit.
- Signal handlers run as ordinary calls, at the return from a system call
  and where the interrupt flag is tested. Linux/Wasm's `signal.c` works this
  way because it cannot rewrite the instruction pointer; the same holds here.

## User space

In stages:

1. **None.** When the initcalls finish and the kernel looks for an init,
   most of the kernel has run.
2. **A program without libc** that makes system calls directly, prints and
   exits. It is compiled to bitcode for the same triple as the kernel,
   translated to a method file, and placed in the initramfs as `/init`.
3. **musl and busybox**, compiled the same way, starting from the patches of
   Linux/Wasm.

The executable format is the translator's method file
([images.md](images.md)). Programs are translated at build time and put into
the initramfs. At `execve`, the kernel calls "load an executable"; the loader
in the run image builds the methods once for a file and places the program's
globals in the memory of every process that runs it. The methods take the address
of the globals from the process, so the same methods serve wherever the
globals are ([0021](../decisions/0021-programs-as-method-files.md)), and the
run image needs neither the translator nor LLVM.

Why not an existing format: ELF requires an MMU (`BINFMT_ELF` has
`depends on MMU` in
[fs/Kconfig.binfmt](https://github.com/torvalds/linux/blob/master/fs/Kconfig.binfmt)),
and FDPIC and flat binaries are formats for machine code. For the layout of
arguments and environment, Linux/Wasm's
[`binfmt_wasm.c`](https://github.com/joelseverin/linux/blob/wasm-7.0/fs/binfmt_wasm.c)
is the model.

Fallback: if loading at `execve` is too slow or too hard, programs in the
initramfs are assembled into methods at build time and saved in the image.

An alternative that was considered: keep executables as bitcode (recognizable
by its first four bytes, see "Magic Numbers" in
[BitCodeFormat.md](https://github.com/llvm/llvm-project/blob/main/llvm/docs/BitCodeFormat.md))
and translate at `execve`. The run image would then need the translator, the
FFI and LLVM.

`vfork` creates a child process whose context chain is a copy of the
parent's, and makes the parent wait until the child calls `exec` or exits
([machine.md](machine.md#exceptions-and-non-local-return)). Linux/Wasm does
not have this; its musl patch says "vfork() is not implemented yet, use
clone() instead"
([patch](https://github.com/joelseverin/linux-wasm/blob/master/patches/musl/0001-NOMERGE-Hacks-to-get-Linux-Wasm-to-compile-minimal-a.patch)).
Copying also works for frames that the JIT compiled.

## Linking

The kernel's linker script orders sections and defines their boundary
symbols. Here the translator does that from the section order table above
([translation.md](translation.md#layout-the-translator-as-linker)).

## What a shell needs

A shell reads from the terminal, waits there, and has to be stopped when a
command it started computes without end. The kernel side needs three things
for that: input on the console, a reader that sleeps until input comes, and
an interrupt that reaches a program between two system calls. All three are
**built** and run in every boot.

### Input on the console

- **In the image**, one more device: a process above the tasks' priority
  that waits for standard input, takes what is there into a queue and
  raises interrupt 1 (`PHARO_IRQ_CONSOLE`). It waits with
  `Stdio stdin waitForData`, which gives the file descriptor to the VM's
  event loop and blocks only this process.
- **In the kernel**, the tty driver gets a handler for that interrupt. It
  calls a new host function, `pharo_host_console_read(buf, size)`, which
  copies up to `size` queued bytes and answers how many, hands them to the
  terminal with `tty_insert_flip_string()` and `tty_flip_buffer_push()`,
  and repeats until the queue is empty. It takes no more than the
  terminal's buffer has room for; what is left stays in the image, and the
  driver's `unthrottle` raises the interrupt again.
- **Measured** (Pharo 15, the project's VM, Linux arm64), with a terminal
  as standard input and another process of the image counting every 10 ms:
  the counter went on during the wait, two bytes written after some
  seconds were read at once as two bytes, and a Ctrl-D arrived as the
  byte 4 ([experiments/stdin](../../experiments/stdin/stdin.st)). The VM reads a terminal with a `read()` that does not block and
  without the C library's buffer (`sqFileReadIntoAt` in the file plugin).
- **Standard input that is not a terminal** (a pipe, a file) is different
  in the VM: it is read with `fread()`. Measured with a pipe: asking for
  64 bytes stopped the whole image until the pipe was closed, and asking
  for one byte at a time left the second byte in the C library's buffer,
  where `waitForData` does not see it, until more input came two seconds
  later. So a pipe or a file is not listened to. `INPUT=file` of
  [tools/boot](../../tools/boot) reads the file to its end before the
  kernel starts (`/dev/stdin` for a pipe), hands the bytes over as if they
  had been typed ahead, and ends them with the terminal's end-of-file
  character, so that a shell that reads commands from a script runs them
  and ends. A pipe that someone writes to while the kernel runs does not
  work this way; that needs the VM to read a pipe as it reads a terminal,
  a candidate for [vm-changes.md](vm-changes.md#candidates).
- **The mode of the real terminal.** [tools/boot](../../tools/boot) takes
  the terminal out of line mode and turns its echo off for the time of
  the boot (`stty -icanon -echo`, put back at the end), so that each key
  arrives at once and the kernel's line discipline does the editing and
  the echo. The terminal's own output processing stays on, which is why
  the kernel's stays off (`OPOST`), and so does its interrupt key: Ctrl-C
  ends the VM. Handing Ctrl-C to the kernel instead is not built.

### Waiting for input

Nothing new is needed in `arch/pharo`. A `read` on the terminal sleeps in
the line discipline, the scheduler finds nothing to run, and the idle task
waits in `pharo_host_idle()`, which any interrupt ends: the image's
`raiseInterrupt:` signals the semaphore the idle task waits on, whichever
device raised it. With input built as above, a reader wakes when a line is
complete. **Ran**, with an `/init` that prints the lines it reads: two
lines typed ahead and the end of input; and on a terminal, a line typed 40
seconds into the boot, a line corrected with backspace, and Ctrl-D.

### An interrupt for a program that makes no system call

An interrupt for the kernel's code arrives only where the kernel enables
interrupts ([As built](#interrupts)). If that were all, a program that loops
without a system call would keep the machine: no tick, no other task, and no
signal would reach it. Four ways to end that:

1. The translator puts a test of a flag at the backward jumps of user
   code ([Delivering interrupts](#delivering-interrupts)). Every loop of
   every program pays for the test, the programs have to be translated
   for it, and the flag is in another object than the program.
2. The device's process calls the handler itself
   (`LPMachine>>preemptive:`). The handler then runs in the wrong
   process and cannot switch tasks, which is the one thing wanted here.
3. The VM calls a method at its own event checks. It needs a VM change.
4. **The device's process puts a call on top of the task's process.**
   When the device runs, the task's process is preempted: it stands at a
   backward jump or at the entry of a method, the places where the VM
   switches processes. The device suspends it, makes a new context whose
   sender is the context the task stood in, and resumes it. The task then
   runs the kernel's interrupt entry as an ordinary call on top of what it
   was doing, in its own process, so the handler can switch tasks, and
   afterwards goes on where it stood. Nothing is paid while no interrupt
   comes, and neither the translator nor the VM changes.

The choice is 4, for user code only. Pharo does the same to signal an
exception in another process (`Process>>signalException:`). **Tried**: a
process in a JIT-compiled loop that checks a sum it computes, and a
process above it that put a call on top of it whenever a delay of 1 ms
ended ([experiments/call-on-top](../../experiments/call-on-top/inject.st)).
Two runs of 6 seconds: 2,039 and 2,417 calls, every one ran exactly once,
and all 20,617 and 33,817 sums were right. In the second run one call
landed on top of another that had not finished; the experiment does
nothing against that, and the mark described below does. One detail decides whether it works: the new context must not
return to the one below it, because a context that was preempted expects
no value, and a return would push one. The call ends by putting the
context it interrupted back as the process's suspended context, from a
helper process, which is how `signalException:` ends too.

What it takes:

- **The image knows when a task runs user code** (built:
  `LPMachine>>userCode:`). The mark is the program object, kept per task.
  The program's side sets it when it enters translated code and clears it
  when it enters the kernel, in the method that passes a system call on. A
  device looks at it for the current task: set, and interrupts enabled,
  means put a call of the program's `interruptedInUserCode` on top;
  otherwise the interrupt stays pending as today and is delivered where
  the kernel enables interrupts. The device clears the mark when it puts
  the call on top, so that a second device does not put another, and the
  mark is set again when the call has ended. Setting the mark delivers
  what became pending while it was clear.
- **A process that waits gets no call** (built). Tried: a call put on top
  of a process that waits on a `Delay` ends the wait, 491 times of 501. A
  method of the program that waits in the image clears the mark before it
  does. When a device finds the task waiting all the same, the clock
  process tries again every 2 ms.
- **The kernel has an entry for it** (built), `pharo_user_interrupt(sp)`, next to
  `pharo_syscall()`: `irqentry_enter_from_user_mode()`, enable interrupts
  once so that the image delivers what is pending, and
  `irqentry_exit_to_user_mode()`, which reschedules and sets up signals
  exactly as the way out of a system call does. `sp` is the program's
  stack pointer at that moment, where a signal frame goes. The image then
  runs the handlers of signal frames as it does after a system call.
- **The stack.** The kernel side of the call runs on the task's kernel
  stack, like a system call. A signal frame is written below the
  program's stack pointer, and translated code keeps nothing there: an
  `alloca` moves the pointer down before the space is used
  (`L2PFunctionCompiler>>emitAlloca:` in llvm2pharo). It moves it with a
  read, arithmetic on small integers and a store, and the VM switches
  processes at none of these, so a program is never preempted with the
  pointer half changed; the pending interrupts rely on the same property.
- **In kernel code nothing changes.** The kernel is not preemptible, and
  it enables interrupts often enough; putting a call on top of kernel
  code is not planned.

The check in every boot is [`alarm.c`](../../tools/user/alarm.c): it sets an
alarm for one second and then loops without a system call, and the signal
ends the loop. In [checks/small-kernel](../../checks/small-kernel) a task
that loops in "user code" is switched away from by the timer's handler, also
with a long primitive or a wait in every round of the loop.

If putting a call on top fails in a way that these checks do not show, the
fallback is way 1, the test at backward jumps.

## As built

The state of `arch/pharo` on the branch `pharo-7.4` (mainline `v7.4`,
[decision 0015](../decisions/0015-arch-pharo-starts-from-mainline.md)), and
where it differs from the design above.

### Building

```sh
make ARCH=pharo LLVM=1 O=BUILD tinyconfig
make ARCH=pharo LLVM=1 O=BUILD vmlinux.bc
```

- The compiler is an unpatched clang 21 for the triple
  `wasm32-unknown-unknown` (one line in `scripts/Makefile.clang`).
- Every object is bitcode: `arch/pharo/Makefile` adds `-emit-llvm` through
  `CC_FLAGS_LTO`, the variable Kbuild already filters out where it needs
  real assembler text (`bounds.s`, `asm-offsets.s`) or a real object
  (`scripts/mod/empty.o`). No wrapper around clang is needed, unlike the
  recipe of [tools/kernel-bitcode](../../tools/kernel-bitcode).
- `EXPORT_SYMBOL` is empty for this architecture (`linux/export.h`),
  because it writes ELF assembler directives, and `-ffreestanding` keeps
  clang from inventing calls to a C library.
- The target `vmlinux.bc` replaces linking: `llvm-link` joins the objects
  listed in `vmlinux.a`, those of `lib/lib.a`, and
  `init/version-timestamp.o` into one module. The target `vmlinux` does not
  work and is not meant to.
- `arch/pharo/kernel/vmlinux.sections` is made next to it from
  `vmlinux.sections.S`, through the C preprocessor like a linker script.
- Four generic files are touched: `scripts/Makefile.clang` (the triple),
  `include/linux/export.h` (see above),
  `scripts/mod/mk_elfconfig.c` (the host tool that reads `empty.o` accepts a
  WebAssembly object and reports 32 bits) and `usr/Makefile` (the object
  that holds the kernel's built-in initramfs is left out, see
  [below](#the-initramfs-and-the-console)).
- The configuration is `tinyconfig` plus `arch/pharo/configs/tiny.config`:
  `PRINTK`; `HZ_100` and `NO_HZ_IDLE`; `BLK_DEV_INITRD` without the
  decompressors; `TTY` without virtual terminals, pseudo terminals and
  `/dev/mem`; `BINFMT_PHARO`; `POSIX_TIMERS`, `PROC_FS` and `BINFMT_SCRIPT`
  for a shell. It compiles without a warning. What
  happens with more turned on is in [kernel-features.md](kernel-features.md).

### The table of sections

One rule per line, in the order of memory: `sec <pattern>` places the
variables of matching sections, `sym <name>` gives the address reached to a
symbol the kernel only declares (`__initcall_start`, `__setup_start`,
`__start___param`, `_end`, ...), `align <n>` rounds up, `alias <a> <b>`
gives a declared variable the address of another (`jiffies` is
`jiffies_64`). The translator reads it
([translation.md](translation.md#layout-the-translator-as-linker)). The
order and the names follow `include/asm-generic/vmlinux.lds.h`.

Different from a linker script:

- Functions are not in memory, so the symbols that bound code (`_stext`,
  `_etext`, `_sinittext`, `__sched_text_start`, ...) all get one address
  below the data: every range of code is empty. Code that asks "is this
  address kernel text" always hears no.
- The stack of the first task (`init_stack`) is an ordinary variable in
  `kernel/setup.c`, not room made by the table.
- A last rule `sec *` catches whatever no rule placed, so that nothing lies
  above `_end`.

### Tasks

- `copy_thread()` asks the image for a task with
  `pharo_host_task_create()`: the function the task starts in, its
  argument, and where its in-memory stack starts. The image answers a
  handle, kept in `thread.host`; the task that called `start_kernel` has
  the handle 0. In the image a task is a `Process` and a `Semaphore`, and
  exactly one task's process runs. Kernel threads are created this way.
  For a `vfork` from a program `copy_thread()` asks with
  `pharo_host_task_clone()` instead, and the task gets a copy of the
  program's calls ([user-space.md](user-space.md#vfork-clone-and-execve));
  for a `fork` with `pharo_host_task_fork()`, and the copy of the calls
  belongs to a copy of the program in a memory of its own; and for a child
  with a stack of its own, as every thread is, with
  `pharo_host_task_thread()` ([user-space.md](user-space.md#threads)).
- One line outside of `arch/pharo` belongs to threads: `kernel/futex/core.c`
  makes the process part of a futex's key, as on a machine with an MMU
  ([0028](../decisions/0028-a-thread-is-another-instance.md#the-one-line-outside-of-archpharo)).
- `__switch_to()` has LKL's shape. It notes the previous task in a
  variable, makes the next one `current` (a variable too,
  `pharo_current_task`) and calls `pharo_host_task_switch(prev, next)`,
  which signals the next task's semaphore and waits on its own. The call
  returns when something switches back, and `__switch_to()` answers the
  task that ran before. No register is saved or restored: a task's C calls
  are the contexts of its process, and the image keeps each task's
  in-memory stack pointer.
- A new task starts in `pharo_task_entry()`, which calls `schedule_tail()`
  and then the task's function, as LKL's `thread_bootstrap` does.
- The first task runs with its in-memory stack at the top of the linear
  memory, in the part kept back from the allocators; every other task runs
  on its own kernel stack of two pages, below the room at its top for a
  user program's saved state (`pt_regs`).
- `arch_release_task_struct()` calls `pharo_host_task_free()`. The image
  only forgets the task: its process waits on a semaphore that nothing
  signals any more, and the garbage collector takes both. No process is
  terminated.
- One switch between two processes through semaphores takes 123 ns, one
  switch through the scheduler of a small kernel 520 ns
  ([measurements](../measurements.md#the-machine-under-the-small-kernel)).

### Interrupts

- The flag that enables interrupts is a variable of the machine object in
  the image, not a variable in the kernel's memory.
  `arch_local_irq_save()`, `arch_local_irq_restore()` and
  `arch_local_save_flags()` are host calls. Saving and restoring costs
  7.8 ns a pair, the same as with the flag in memory, and how an interrupt
  is delivered can change without compiling the kernel again.
- Interrupts are delivered by the second of the three designs
  ([above](#delivering-interrupts)). A device, which is a process of the
  image above the tasks' priority, marks an interrupt as pending. When
  `pharo_host_irq_restore()` enables interrupts and some are pending, the
  image calls `pharo_do_irq()` for each, the lowest number first, with
  interrupts disabled, and enables them when the last call has returned.
  The handler runs in the task's own process, as an ordinary call on top
  of whatever the kernel was doing, so only one process ever touches the
  kernel's state.
- `arch_cpu_idle()` calls `pharo_host_idle()`, which waits on a semaphore
  until an interrupt is pending, and then enables interrupts once.
- In the kernel's own code an interrupt arrives only where the kernel enables
  interrupts. A loop in the kernel that never does is not interrupted: the
  translator inserts no test of the flag at backward jumps. A user program
  is interrupted in any loop
  ([above](#an-interrupt-for-a-program-that-makes-no-system-call)).
- The first design exists in the image as `LPMachine>>preemptive:`: the
  device's process calls the handler itself, and the task is stopped at a
  backward jump or a call. Such a handler cannot switch tasks, and the
  kernel does not run this way. The third design, in the VM, is not built.
- `pharo_do_irq()` is `irq_enter()`, `generic_handle_irq()`, `irq_exit()`.
  There are 32 interrupt numbers with `dummy_irq_chip` and
  `handle_simple_irq`; number 0 is the timer. The `pt_regs` it passes to
  `set_irq_regs()` is one static structure that says "kernel mode".

### Time

- The clocksource `pharo` reads `pharo_host_clock_ns()`: nanoseconds since
  the machine started, in steps of a microsecond (the VM's primitive 240).
  It never goes back, and it does not count the time during which the
  image was saved and closed.
- The clock event is a one-shot timer. `set_next_event` calls
  `pharo_host_timer_arm()` with nanoseconds from now; arming again
  replaces what was armed. In the image one process sleeps until the
  deadline and raises interrupt 0.
- **The timer interrupt arrives up to 2 ms late** (median 1.6 ms for a
  timer every millisecond): a process that waits for a time wakes only
  when the VM's heartbeat next looks at the clock
  ([measurements](../measurements.md#the-machine-under-the-small-kernel)).
  The kernel therefore ticks 100 times a second (`HZ_100`) and not at all
  while it idles (`NO_HZ_IDLE`). Time does not drift, because the
  clocksource reads the clock itself.
- `__ndelay()` and `__udelay()` wait for the host's clock in a loop;
  nothing is calibrated.
- There is no persistent clock (`read_persistent_clock64()` is the
  kernel's empty default), so the wall clock starts in 1970.

### Stopping

- `machine_halt()` and `machine_power_off()` call `pharo_host_halt(0)`,
  `machine_restart()` calls `pharo_host_halt(1)`. The image stops the
  machine's processes and hands the number to whoever started the kernel
  (`LPKernelMachine>>boot` answers it). The image is neither saved nor
  quit.
- `panic()` ends in a loop that waits for someone to look at the machine.
  A notifier that is called last hands the message to
  `pharo_host_panic()`; the image raises an `LPKernelPanic` in the task,
  the machine stops, and whoever started it gets an `LPMachineError` from
  which the C functions that were running can still be listed
  ([tools/boot](../../tools/boot) prints them).

### The initramfs and the console

- No initramfs is part of the kernel. Kbuild's `usr/initramfs_data.S` is
  assembler that includes the archive, and here every object is bitcode,
  so `usr/Makefile` leaves that object out for this architecture. The two
  symbols that bound the built-in archive are variables of
  `kernel/setup.c` that describe an empty one.
- The image hands over an uncompressed cpio archive as an initrd.
  `setup_arch()` asks for its size (`pharo_host_initrd_size()`, 0 when
  there is none), has it copied to the top of the memory the kernel owns,
  just below the part kept back for the machine's stack
  (`pharo_host_initrd_read()`), and reserves it with
  `reserve_initrd_mem()`. Generic code unpacks it into the root file
  system and frees it.
- `/dev/console` opens the terminal behind the registered console, so
  with `CONFIG_TTY` the console has a tty driver (`ttyPharo`, one line)
  that writes to the image's standard output. Output is not processed
  (`OPOST` is off).
- What is typed comes with interrupt 1 (`PHARO_IRQ_CONSOLE`). The handler
  moves characters from the image to the terminal's buffer with
  `pharo_host_console_read()`, as many as the buffer has room for, and
  only while the terminal is open and the line discipline has room; until
  then they stay in the image, and opening the terminal and `unthrottle`
  raise the interrupt themselves. In the image, `LPKernelMachine` queues
  what `type:` is given, and a device process waits on the stream named
  with `input:`. How [tools/boot](../../tools/boot) feeds it, and why a
  pipe is not listened to, is in
  [Input on the console](#input-on-the-console).
- There is no block device.

### The network device

With `CONFIG_PHARO_NET`, `kernel/net.c` registers `eth0` when the image has
a device for the machine. Three host functions carry its configuration and
whole Ethernet frames, and interrupt 2 (`PHARO_IRQ_NET`) says that one has
arrived. How it is used and what it costs is in [network.md](network.md).

### Copying memory

`memcpy`, `memmove` and `memset` have no body in the kernel.
`include/asm/string.h` defines `__HAVE_ARCH_MEMCPY` and its two siblings
and declares the functions, so `lib/string.c` leaves its own out, and a
call becomes a message to the image like a call of a function of
`asm/host.h`. The image answers with block operations on the memory
(`fn_memcpy:_:_:` and the others, methods of `L2PMachine` in the package
LinuxPharo-Machine). The C library leaves the same three to the
machine, and both kinds of program inherit the same methods.

- **The answers are those of the C functions**: the destination; a length
  of 0 touches nothing, wherever the addresses point; `memset` writes the
  low byte of its value. Lengths are unsigned.
- **`memmove`.** The VM's copy (primitive 105) goes upwards byte by byte,
  which is right for overlapping ranges only when the bytes move down.
  Bytes that move up onto themselves are first copied out of the memory.
- **A range that ends outside of the memory** is an error before anything is
  written: it stops the machine when the kernel asked for the copy, and is a
  `SIGSEGV` for the process when a program did. The C loops wrote up to the last byte
  first.
- **Short lengths.** A copy of one byte already costs no more than the C
  loop did, because the call was there before and the copy is one more.
  Only `memset` needed care: Pharo's way to fill a range is a series of
  copies that double. Up to 64 zeros are one copy of a constant instead,
  and up to 12 other bytes are written one by one. Between 2 and 32 bytes
  of another value can still take a little longer than in C, and the
  kernel hardly asks for that.
- **Constant lengths.** clang turns a copied structure into loads and
  stores or into its own copy operation, which the translator writes in
  place. A `memcpy` that the source calls by name stays a call, whatever
  its length, because the kernel is compiled with `-ffreestanding`.
- `strlen`, `memcmp` and the other loops of `lib/string.c` stay as they
  are. The VM has no primitive that looks for a byte or compares ranges in
  the middle of an object, and a loop written in Pharo still goes byte by
  byte (`strlen`: 9.5 ns a byte against 13.8 for the translated one, on a
  busy machine).

What it changed is in
[measurements](../measurements.md#copying-in-blocks).

### What differs from the design

| Design | As built | Why |
|---|---|---|
| A boot method hands the command line to an entry function of `arch/pharo`, which calls `start_kernel` | The image calls `start_kernel` itself. `setup_arch` asks the host for the command line (`pharo_host_command_line`) | Nothing has to happen before `start_kernel`: the running task and the interrupt flag are variables with initial values. A host call keeps the command line out of the layout |
| `NO_HZ_IDLE` | `NO_HZ_IDLE` and `HZ_100`, both from `configs/tiny.config` | The timer is late by up to one heartbeat of the VM, 2 ms |
| `mm/init.c` hands memory to memblock | `setup_arch` does (`memblock_add`, `memblock_reserve` up to `_end`); `mm/init.c` holds `arch_zone_limits_init` | In v7.4 generic code initializes zones and the memory map itself and asks the architecture only for the zone limits |
| The lowest 64 KiB unused; the rest given to memblock | Also the top 4 MiB (`CONFIG_PHARO_STACK_RESERVE_MB`) are kept back | The translator's stack for objects whose address is taken grows down from the top of memory, and the first task runs on it |
| The console registers as an early console and a console | One console, registered at the start of `setup_arch` with `CON_PRINTBUFFER` | It replays everything printed since the first `printk`, and no second console is needed |
| `kernel/asm-offsets.c` hands structure offsets to assembler | It is empty | There is no assembler source |
| `size_t` as asm-generic defines it for 32 bits | `uapi/asm/posix_types.h` makes it `unsigned long` | That is clang's `size_t` for the borrowed triple |
| The interrupt flag is a variable of the kernel; the kernel reads the pending interrupts and replays them | The flag and the pending interrupts are in the image, which calls `pharo_do_irq()` | It costs the same, and the way of delivering can change without a new kernel |
| The translator inserts tests of the flag at the backward jumps of user code | It inserts none. The image puts a call on top of the program | Nothing is paid while no interrupt comes |
| "End a task" terminates the `Process` | The image forgets the task and the garbage collector takes its process | Nothing refers to the process any more, so there is nothing left to do |
| The clocksource counts microseconds | Nanoseconds, in steps of a microsecond | The kernel's clocksource and the timer use one unit |
| The clock is primitive 240 | Primitive 240 less the time at the start and the time the image was closed | A saved image must not see time jump |
| Halt and restart save the image and quit | Both stop the machine and hand a number to whoever started it | The kernel is translated into an image that is not saved ([tools/boot](../../tools/boot)) |
| A panic raises an exception or quits the image | It raises an `LPKernelPanic` in the task that panicked | The C functions that were running can then be listed |
| The initramfs is part of the kernel image | The image hands it over as an initrd | The object that would hold it is assembler |
| Console input from a process that waits on standard input | That for a terminal; a file or a pipe is read to its end before the kernel starts | The VM reads a pipe with `fread()`, which stops the image or holds bytes back |

### Files

| File | Holds |
|---|---|
| `Kconfig`, `Kconfig.debug`, `Makefile`, `Kbuild`, `configs/tiny.config` | The configuration and the bitcode build |
| `include/asm/host.h` | Every function the kernel asks of the image, with what each promises: console output and input, command line, memory size, initrd, tasks, interrupts, clock and timer, idle, loading and entering a program, halt and panic |
| `include/asm/string.h` | The three functions that move memory, declared and [left to the image](#copying-memory) |
| `include/asm/current.h`, `irqflags.h` | The running task, a variable; the interrupt flag, three host calls |
| `include/asm/uaccess.h`, `mmu.h`, `mmu_context.h`, `mm/user.c` | The memory of user programs: the accessors as calls to the image, the handle of a process's memory and what happens to it at `fork`, `execve`, a switch and the end, and the system calls that map and unmap ([user-space.md](user-space.md#memory)) |
| `include/asm/page.h`, `pgtable.h`, `processor.h`, `ptrace.h`, `thread_info.h`, `elf.h`, `setup.h`, `unistd.h`, `vmalloc.h` | What asm-generic does not provide; the other headers are `generic-y` |
| `include/uapi/asm/` | `byteorder.h`, `posix_types.h`, `ptrace.h`, `sigcontext.h`, `unistd.h` (the generic system call table) |
| `kernel/setup.c` | `setup_arch`, memory, the initrd |
| `kernel/console.c` | The console, its terminal, and the terminal's input |
| `kernel/process.c` | Tasks, idling |
| `kernel/traps.c` | Errors in a program's code ([user-space.md](user-space.md#errors-in-a-programs-code)) |
| `kernel/net.c` | The network device, when it is configured |
| `kernel/kallsyms.c` | An empty table of names, when it is configured |
| `kernel/irq.c`, `time.c`, `lib/delay.c` | Interrupts; the clocksource and the clock event; delays |
| `kernel/reboot.c` | Halt, restart, the panic notifier |
| `mm/init.c` | The zone limits |
| `kernel/syscall.c`, `signal.c`, `ptrace.c`, `binfmt.c`, `include/asm/syscall.h`, `syscall_wrapper.h`, `entry-common.h` | The system call entry, signal frames and the loader of executables ([user-space.md](user-space.md)) |
| `kernel/vmlinux.sections.S` | The table of sections |

The Pharo side is `LPMachine` (tasks, interrupts, time, stopping) and its
subclass `LPKernelMachine` (console, command line, memory size, initrd) in
[`src/`](../../src); [checks/small-kernel](../../checks/small-kernel)
checks `LPMachine` with a kernel of a few hundred lines, and
[tools/boot](../../tools/boot) starts the real one.
