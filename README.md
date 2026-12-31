# linux-pharo

linux-pharo is a port of the Linux kernel to the Pharo virtual machine. The
VM is treated as a machine in its own right and gets its own architecture
directory, `arch/pharo`. The goal is that

```sh
pharo vmlinux.image
```

boots Linux inside a Pharo image and prints the kernel's boot log on Pharo's
standard output.

- Every C function of the kernel becomes one Pharo method (Sista V1
  bytecode). There is no CPU emulator in between.
- Kernel memory is one `ByteArray`. A kernel task is a Pharo `Process`. An
  interrupt is a high-priority `Process` and a flag. The clock, the console
  and the disk are Pharo classes.
- The VM is changed as well: it gets instructions made for the kernel
  (linear memory access, 32-bit arithmetic). On a VM without them the same
  kernel still runs, only slower.
- On the kernel side, `arch/pharo` is a port with one CPU, no MMU, no
  preemption and no modules.

This repository is the entry point of the project. It holds the
documentation of the whole project (the design, the decisions with their
reasons, a dated log that includes what did not work, and the
measurements), the Pharo side of the kernel (`src/`), and the script that
fetches, builds and boots everything. The other repositories carry only a
README about how to use them and what works there.

## Status

**The kernel boots to its init, and there is no shell yet.** `arch/pharo`
exists on mainline v7.4, the whole kernel (6,878 functions) is translated,
and `start_kernel` prints the kernel's banner and its boot messages on
Pharo's standard output, runs the initcalls with kernel threads, interrupts
and a timer provided by the image, unpacks an initramfs and runs its
`/init`: a small program that prints a few lines and then becomes a second
one, which prints through a C library ([log](docs/log.md#linux)). The run
ends when that program exits. The project started on 2026-12-31.

Works today:

- [llvm2pharo](https://github.com/linux-pharo/llvm2pharo) reads LLVM bitcode
  from Pharo through libLLVM's C API and translates functions into Pharo
  methods, on a pinned Pharo 15 image. Its small C test functions (loops, a
  struct on the C stack, function pointers, 64-bit arithmetic, a switch,
  signed and unsigned comparisons, shifts) give the same results as the same
  C compiled to WebAssembly and run by node, for 1,000 inputs each. It
  implements what those functions and the first files of the kernel's `lib/`
  needed, and it can count what a set of bitcode files needs and what of
  that is still missing, which is how the next thing to implement is chosen.
  Its README has the current details.
- Real kernel code runs as Pharo methods: nineteen files of the kernel's
  `lib/` (strings, sorting, number parsing, `vsnprintf`, CRCs, 64-bit
  division, bitmaps; 262 functions), compiled by an unpatched clang without
  the kernel's build system, give the same answers as the reference for
  17,000 calls ([checks/kernel-lib](checks/kernel-lib)).
- The Pharo VM builds from source on Linux aarch64 with a workaround, and
  the result starts a Pharo 14 image ([log](docs/log.md#pharo-vm)).
- The first VM change is on the `linux-pharo` branch of
  [the fork](https://github.com/linux-pharo/pharo-vm): the JIT compiles
  methods with up to 255 literals instead of 60. A loop in a method with 61
  to 253 literals ran in about 48 ms instead of about 220 ms
  ([measurements](docs/measurements.md#the-jit-literal-limit)). Upstream's
  test suite has not been run against it yet.
- Small experiments that the design rests on: a loop with two entry points
  written with raw bytecode jumps runs correctly under the JIT, libLLVM can
  be called from Pharo over the FFI, and a 256 MiB `ByteArray` can be
  allocated and pinned ([measurements](docs/measurements.md)).

Does not work yet:

- More user space than one program at a time: the kernel starts a small
  `/init` without a C library from its initramfs, and that becomes a
  program that calls `printf` from musl
  ([user space](docs/design/user-space.md)). No shell, no second process,
  no floating point, no input from the console yet.
- Speed. The translated test functions run 10 to 100 times slower than the
  WebAssembly reference.
- Any VM instruction for the kernel. The VM changes so far are a limit
  constant and a fix in the JIT.
- The file format for translated methods and the image that runs the kernel:
  today the kernel is translated again at every boot.

The order of the work and the check that ends each stage are in
[docs/design/plan.md](docs/design/plan.md).

## Try it

On Linux, x86_64 or arm64:

```sh
git clone https://github.com/linux-pharo/linux-pharo.git
cd linux-pharo
./build.sh
```

`build.sh` fetches the versions named in [`versions.lock`](versions.lock)
(the kernel fork at one commit without its history, llvm2pharo, the C
library, the Pharo VM and the Pharo image; about 2.3 GB on disk), compiles
the kernel to LLVM bitcode, translates it to Pharo methods, builds the C
library, packs a small init and a program that uses the library into an
initramfs and calls `start_kernel`. On sixteen cores it takes a little
over two minutes. It installs
nothing; it needs clang 21 with `llvm-link`, `ld.lld` and the shared
libLLVM (from [apt.llvm.org](https://apt.llvm.org/): `clang-21 lld-21
llvm-21 libllvm21`), and `git make gcc flex bison bc curl unzip python3`,
and names what is missing. `./build.sh --local` uses clones of the kernel,
of llvm2pharo and of musl-pharo next to this directory instead of fetching
them.

What appears, from a run on arm64:

```text
[pharo] 6878 functions translated in 15 s; 0 stop at an instruction that could not be, 0 could not be at all and stop when called
[pharo] initrd: 51200 bytes
[pharo] calling start_kernel
Linux version 7.4.0+ (linux@pharo) (Ubuntu clang version 21.1.8 (...), Ubuntu LLD 21.1.8) #1 Thu Dec 31 17:20:14 UTC 2026
printk: legacy console [pharo0] enabled
Zone ranges:
  Normal   [mem 0x0000000000000000-0x0000000003bfffff]
Movable zone start for each node
Early memory node ranges
  node   0: [mem 0x0000000000000000-0x0000000003bfffff]
Initmem setup node 0 [mem 0x0000000000000000-0x0000000003bfffff]
Kernel command line: 
printk: log buffer data + meta data: 131072 + 409600 = 540672 bytes
Dentry cache hash table entries: 8192 (order: 3, 32768 bytes, linear)
Inode-cache hash table entries: 4096 (order: 2, 16384 bytes, linear)
Built 1 zonelists, mobility grouping on.  Total pages: 15360
mem auto-init: stack:all(zero), heap alloc:off, heap free:off
SLUB: HWalign=32, Order=0-1, MinObjects=0, CPUs=1, Nodes=1
NR_IRQS: 64
clocksource: jiffies: mask: 0xffffffff max_cycles: 0xffffffff, max_idle_ns: 19112604462750000 ns
clocksource: pharo: mask: 0xffffffffffffffff max_cycles: 0x1cd42e4dffb, max_idle_ns: 881590591483 ns
pid_max: default: 32768 minimum: 301
Mount-cache hash table entries: 1024 (order: 0, 4096 bytes, linear)
Mountpoint-cache hash table entries: 1024 (order: 0, 4096 bytes, linear)
VFS: Finished mounting rootfs on nullfs
Memory: 59896K/61440K available (0K kernel code, 447K rwdata, 72K rodata, 12K init, 159K bss, 1332K reserved, 0K cma-reserved)
clocksource: Switched to clocksource pharo
workingset: timestamp_bits=30 (anon: 25) max_order=14 bucket_order=0 (anon: 0)
Unpacking initramfs...
Freeing initrd memory: 48K
Freeing unused kernel image (initmem) memory: 12K
This architecture does not have kernel memory protection.
Run /init as init process
init: hello from user space
init: argument /init
init: environment HOME=/
init: environment TERM=linux
init: lines printed 3
hello from /hello: printf works, 0 arguments, 40 + 2 = 42
Kernel panic - not syncing: Attempted to kill init! exitcode=0x00000000

[pharo] stopped: LPMachineError: task 1: LPKernelPanic: Attempted to kill init! exitcode=0x00000000
[pharo]   in pharo_host_panic
[pharo]   in pharo_panic
[pharo]   in atomic_notifier_call_chain
[pharo]   in vpanic
[pharo]   in panic
[pharo]   in do_exit
[pharo]   in do_group_exit
[pharo]   in __pharo_sys_exit_group
[pharo]   in pharo_syscall
[pharo]   in pharo_host_enter_user

found:   Linux version
found:   Kernel command line:
found:   VFS: Finished mounting rootfs
found:   clocksource: Switched to clocksource pharo
found:   Unpacking initramfs
found:   Run /init as init process
found:   init: hello from user space
found:   init: lines printed 3
found:   hello from /hello: printf works, 0 arguments, 40 + 2 = 42
```

The lines that start with `init:` are printed by a program: the small
[`/init`](tools/user/init.c) that `build.sh` compiles and packs into the
initramfs. When it is done it becomes [`/hello`](tools/user/hello.c) with
`execve`, a program that calls `printf` from the C library
([musl-pharo](https://github.com/linux-pharo/musl-pharo)). That one exits,
and a kernel whose init exits panics; the panic is
handed to the image, which ends the run. The script ends with success when
the log contains the lines of
[`tools/boot/expected-lines.txt`](tools/boot/expected-lines.txt), and the
[boot workflow](.github/workflows/boot.yml) runs the same on x86_64 and
arm64 for every change, so a change that stops the kernel earlier is
noticed.

## Repositories

| Repository | What it holds | State |
|---|---|---|
| [linux-pharo/llvm2pharo](https://github.com/linux-pharo/llvm2pharo) | The translator from LLVM IR to Pharo methods. MIT | Public. Translates its small test functions; implements what the first files of the kernel's `lib/` need |
| [linux-pharo/pharo-vm](https://github.com/linux-pharo/pharo-vm) | Fork of [pharo-project/pharo-vm](https://github.com/pharo-project/pharo-vm). The VM changes live on its branch [`linux-pharo`](https://github.com/linux-pharo/pharo-vm/tree/linux-pharo), rebased onto upstream. MIT | Public. One change so far: the JIT's literal limit, 60 to 255 |
| linux-pharo/linux-pharo (this one) | What spans the repositories: the documentation (`docs/`) and the site built from it (`site/`) now; later scripts for jobs across repositories (`tools/`), checks against kernel sources (`checks/`), patches for other projects (`patches/`), the script that fetches and builds everything and the record of version combinations that worked. Also the Pharo side of the kernel (memory, tasks, interrupts, clock, console), the image that runs it, patches for musl and busybox | Public. The documentation and its site, the Pharo side of the kernel and of user programs (`src/`), `build.sh` with `versions.lock`, checks and tools |
| [linux-pharo/linux](https://github.com/linux-pharo/linux) | Fork of [torvalds/linux](https://github.com/torvalds/linux) with `arch/pharo` and drivers. GPL-2.0 | Public. Branch `pharo-7.4`: the configuration, the build to bitcode, `setup_arch`, the console, tasks, interrupts, the clock and the timer |

Why four, and how they are tied together, is in
[decision 0008](docs/decisions/0008-four-repositories.md). What spans
repositories lives here, and what one repository uses stays there, so that
each can be used alone
([decision 0013](docs/decisions/0013-shared-tooling-lives-in-the-entry-repository.md)).
Builds and tests run on GitHub Actions, large one-off jobs on rented
compute, and only small checks locally
([decision 0014](docs/decisions/0014-where-heavy-work-runs.md)).

The project is developed on Pharo 15, the version under development, with a
pinned image build ([decision 0012](docs/decisions/0012-build-on-pharo-15.md)).
The first day's work and all numbers in the measurements were done on
Pharo 14 and say so.

## Map of the documentation

The same pages can be read as a site with search:
<https://linux-pharo.github.io/>.

| Where | What |
|---|---|
| [docs/design/](docs/design/README.md) | The design. Start with the [overview](docs/design/overview.md). Every statement is marked as checked against a source or as not verified |
| [docs/decisions/](docs/decisions/README.md) | One record per decision: date, reasons, options not taken, when to turn back |
| [docs/log.md](docs/log.md) | Dated notes per repository, including the turns the project took and what failed |
| [docs/measurements.md](docs/measurements.md) | Numbers measured so far, with the commands. They are single runs and only rough guides |

## The name

Ports of the kernel are commonly named `linux-<architecture>`, for example
[linux-riscv](https://github.com/linux-riscv) and
[linux-m68k](http://www.linux-m68k.org/). The architecture here is `pharo`.
The project was first called pharo-linux, which reads as "Pharo for Linux";
see [decision 0011](docs/decisions/0011-the-name-is-linux-pharo.md).

## Public from the first day

Every repository of this project is public from the day it is created,
before anything works. The process is part of the record: unfinished states,
changes of direction and failed attempts stay in the history instead of
being cleaned up before a first release. See
[decision 0009](docs/decisions/0009-public-from-the-first-day.md).

Much of the code and text here is written with an AI model under the
direction of the maintainer; commits carry a `Co-Authored-By:` line where
that is the case.

## License

MIT for what is written in this repository; see [LICENSE](LICENSE). The
kernel fork is GPL-2.0, as the kernel is.

## Trademarks and affiliation

Linux® is the registered trademark of Linus Torvalds in the U.S. and other
countries. Pharo is the language and environment developed by the
[Pharo](https://pharo.org/) community. linux-pharo is an independent project.
It is not affiliated with, sponsored by or endorsed by Linus Torvalds, the
Linux Foundation, the Pharo Consortium or the Pharo project.
