# The kernel side: arch/pharo

What the port inside the kernel tree consists of: its configuration, its
files, the services it asks of Pharo, and how interrupts, tasks, memory, time
and user space are meant to work.

**Nothing on this page has been built.** No file of `arch/pharo` exists. The
whole page is a design and is not verified, except where a statement names
the existing port it was read from. Those ports are LKL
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
| `UACCESS_MEMCPY`, `GENERIC_STRNCPY_FROM_USER`, `GENERIC_STRNLEN_USER` | Kernel and user share one memory; access is a copy | LKL, Linux/Wasm, User Mode Linux without MMU |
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
| Load an executable (address, length) | The loader builds methods from a method file and places its globals in free linear memory |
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

- At boot, one `ByteArray` is allocated (its size from `mem=` on the command
  line) and pinned. The data sections of the kernel are copied to its start
  and the rest is given to memblock.
- The lowest 64 KiB are not used. Linux/Wasm starts its kernel at 0x10000
  for the same reason: so that NULL and its neighbourhood are never valid.
- Pages are 4 KiB. Without an MMU, `mmap` follows the no-MMU rules
  ([nommu-mmap.rst](https://github.com/torvalds/linux/blob/master/Documentation/admin-guide/mm/nommu-mmap.rst)).

## Clock

- The clocksource is the "read the clock" service, in microseconds.
- The clockevent is one-shot. `set_next_event` calls "arm the timer", and the
  interrupt process sets the timer flag when it fires.

## Console and block device

- Console output needs only "write characters", and that is enough up to the
  first `printk`. For input, a process waits on Pharo's standard input,
  takes characters and sets an interrupt flag. Whether waiting on standard
  input blocks the whole VM has not been checked.
- No block device at first: the initramfs is part of the kernel image.
  Later, a small driver that calls "read, write a block" synchronously. LKL
  instead serves virtio devices from the host side; if networking is ever
  wanted, that is the direction to move in.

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
in the run image builds the methods and places the program's globals in free
linear memory. Addresses are assigned at that moment, so position-independent
code is not needed, and the run image needs neither the translator nor LLVM.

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
Whether copying works for frames that the JIT compiled is not known.

## Linking

The kernel's linker script orders sections and defines their boundary
symbols. Here the translator does that from the section order table above
([translation.md](translation.md#layout-the-translator-as-linker)), with
wasm-ld as the fallback for layout.
