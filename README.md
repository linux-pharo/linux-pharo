# linux-pharo

A computer whose processor is the Pharo virtual machine, and the Linux that
runs on it. Switch it on, it starts from its disk, and you log in:

```sh
git clone https://github.com/linux-pharo/linux-pharo.git
cd linux-pharo
./build.sh fetch
tools/computer/power-on.sh
```

```text
Linux 7.4.0+ on pharo, a computer in a Pharo image (/dev/ttyPharo0)

pharo login: root
root@pharo:~# uname -srm
Linux 7.4.0+ pharo
```

It has what a computer has: a disk that keeps what you write over `reboot`
and a power failure, a network card that reaches the Internet, a clock, and
`/dev/kvm` when your own computer has one
([one computer](docs/design/computer.md)). The first start builds
everything, which takes some minutes ([what it needs](#try-it)); every later one
takes about a second.

Underneath is a port of the Linux kernel. The VM is treated as a machine in
its own right and gets its own architecture directory, `arch/pharo`, and the
kernel boots inside a Pharo image.

- Every C function of the kernel becomes one Pharo method (Sista V1
  bytecode). There is no CPU emulator in between.
- The kernel's memory is one `ByteArray`, and every process has another one.
  A kernel task is a Pharo `Process`. An interrupt is a high-priority
  `Process` and a flag. The clock, the console and the network device are
  Pharo classes.
- The VM is changed as well: its JIT accepts bigger methods, and some
  mistakes are repaired. It has no new instructions, so a method of the
  kernel is ordinary bytecode.
- On the kernel side, `arch/pharo` is a port with one CPU, no MMU, no
  preemption and no modules.

This repository is the entry point of the project. It holds the
documentation of the whole project (the design, the decisions with their
reasons, a dated log that includes what did not work, and the
measurements), the Pharo side of the kernel (`src/`), and the script that
fetches, builds and boots everything. The other repositories carry only a
README about how to use them and what works there.

## Status

**The kernel boots to a shell.** `arch/pharo` exists on mainline v7.4, the
whole kernel (7,480 functions) is translated, and `start_kernel` prints
the kernel's banner and its boot messages on Pharo's standard output, runs
the initcalls with kernel threads, interrupts and a timer provided by the
image, unpacks an initramfs and runs its `/init`. Programs run as child
processes, among them the shell of an unchanged busybox, which runs a
script and takes commands typed at its prompt: `ls /proc` lists the
kernel's files ([log](docs/log.md#linux)). Every process has a memory of
its own, and `fork` works: busybox's `ash` runs a script of subshells,
pipes and commands in the background
([decision 0025](docs/decisions/0025-a-memory-of-its-own-for-every-process.md)).
TinyCC, unchanged, runs there too and compiles a whole Linux 2.4.26 in half
a minute, the same bytes as outside; the result starts on an emulated PC
([tools/tinycc](tools/tinycc)). So does mruby 3.3.0, unchanged, with or
without floating point: blocks, exceptions, its garbage collector, fractions
and `mirb` print what they print outside
([tools/user](tools/user/README.md#mruby)), and so does busybox's `awk`.
A machine reaches the Internet, and is reached, through a gateway written in
Pharo ([network](docs/design/network.md#out-to-the-internet-and-in)). It is
a computer with a disk, a clock and a network card: it starts from the disk
to `login:`, and what is written is there after `reboot`
([one computer](docs/design/computer.md)). There is
no memory shared between processes, and it is slow. The project started on 2026-12-31.

Works today:

- [llvm2pharo](https://github.com/linux-pharo/llvm2pharo) reads LLVM bitcode
  from Pharo through libLLVM's C API and translates functions into Pharo
  methods, on a pinned Pharo 15 image. It translates every function of this
  kernel. Its sixteen small C test functions give the same results as the
  same C compiled to WebAssembly and run by node, for 1,000 inputs each. It
  can also count what a set of bitcode files needs and what of that is still
  missing. Its README has the details.
- The kernel and its programs also run without the translator. They are
  translated once and written to method files, and Pharo's minimal image
  (14 MB with the kernel in it; no FFI, nothing of LLVM) loads the kernel's
  and boots it: the init, the programs it starts and the busybox shell are
  loaded from their method files when the kernel starts them
  (`METHOD_FILES=1 ./build.sh boot`,
  [images](docs/design/images.md)). A program is one class, and every
  process that runs it is an instance of that class: its methods take the
  addresses of the program's variables from the process, so starting a
  program again, at whatever address, translates and loads nothing
  ([decision 0021](docs/decisions/0021-programs-as-method-files.md)).
- Several machines run in one image, each with an `eth0` on a switch
  written in Pharo: they `ping` each other and send files with `nc`, and a
  rule in the switch's table delays or drops what you choose
  (`tools/network/pair.sh`, [network](docs/design/network.md)). A Linux in
  QEMU can be on the same switch (`tools/network/qemu.sh`), and the window of
  GNS3 can place, link and start such machines and open their consoles
  (`tools/network/gns3.sh`). The switch
  ([mininet-pharo](https://github.com/linux-pharo/mininet-pharo)), the cable
  to QEMU ([gns3-pharo](https://github.com/linux-pharo/gns3-pharo)) and a
  switch that runs P4 programs
  ([p4-pharo](https://github.com/linux-pharo/p4-pharo)) are projects of
  their own.
- Ten machines of one kernel start in one image in about two seconds, and the
  `docker` command runs, lists, reads, stops and removes them (`docker run`,
  `logs`, `stop`, `rm`, `ps`, `inspect`, `-e`, `-p`) through a server written
  in Pharo; `docker run -it` opens a shell to type in, and `docker exec -it`
  a second one in the same Linux (`tools/machines/serve.sh`,
  [hypervisor](docs/design/hypervisor.md))
- Real kernel code runs as Pharo methods: nineteen files of the kernel's
  `lib/` (strings, sorting, number parsing, `vsnprintf`, CRCs, 64-bit
  division, bitmaps), compiled by an unpatched clang without the kernel's
  build system, give the same answers as the reference for 18,000 calls
  ([checks/kernel-lib](checks/kernel-lib)).
- The VM has eleven commits on top of upstream, on the `linux-pharo` branch
  of [the fork](https://github.com/linux-pharo/pharo-vm). The JIT compiles
  methods with up to 255 literals (60 before) and 17,465 bytes of bytecode
  (2,173 before), which made a loop in the shell about twice as fast
  ([measurements](docs/measurements.md#big-methods-compiled-by-the-jit)).
  Upstream's VM tests pass on x86_64 and arm64. Most of the commits are also
  open as pull requests upstream
  ([list](docs/design/vm-changes.md#what-is-on-the-branch)). GitHub's
  runners build the VM for both machines, and `build.sh` fetches the result.
- A program finds a `/dev/kvm`, when your computer has one that you may open,
  and runs guests on the real CPU: a small C program starts an x86_64 Linux
  inside of the Linux inside of Pharo (`tools/kvm/run.sh`,
  [kvm](docs/design/kvm.md)). Tried on x86_64 only
- You can debug the kernel like an ordinary program: count, stop, watch and
  replace its C functions while it runs
  ([skills/debugging](skills/debugging/SKILL.md)).

Does not work yet:

- In user space: memory shared between processes. What runs is in
  [user space](docs/design/user-space.md): programs with musl, threads, signals,
  `setjmp`, `fork`, `vfork` and `execve`, two shells of busybox, and a
  compiler.
- Speed. TinyCC, a real program, takes 10 to 11 times as long here as
  outside of Pharo ([measurements](docs/measurements.md#a-kernel-compiled-inside)).
  Other programs can be slower still. What takes the time is in
  [performance](docs/design/performance.md).
- More than one processor. This Linux has one, however many the computer has
  ([plan](docs/design/plan.md#one-pharo-on-a-large-machine)).

The order of the work and the check that ends each stage are in
[docs/design/plan.md](docs/design/plan.md).

## Try it

The four commands at the top of this page switch the computer on. They work
on Linux, x86_64 or arm64, and need no root. The first time,
`tools/computer/power-on.sh` compiles the kernel to LLVM bitcode, translates it
to Pharo methods, and installs a small system (musl and busybox) on a disk,
which is a file. Log in as `root`; there is no password. `reboot` starts it
again, `poweroff` ends it.

`./build.sh` alone builds a smaller kernel without disk and network, and
boots it with a set of test programs, which is how every change is checked.
It fetches the versions named in [`versions.lock`](versions.lock)
(the kernel fork at one commit without its history, llvm2pharo, the C
library, the two network projects, busybox, the Pharo VM and the Pharo
image; about 2.3 GB on disk),
compiles the kernel to LLVM bitcode, translates it to Pharo methods, builds
the C library and busybox, packs them with a small init and a few test
programs into an initramfs and calls `start_kernel`. GitHub's runners do
this and a second boot in about four minutes. It installs
nothing; it needs clang 21 with `llvm-link`, `ld.lld` and the shared
libLLVM (from [apt.llvm.org](https://apt.llvm.org/): `clang-21 lld-21
llvm-21 libllvm21`), and `git make gcc flex bison bc curl unzip python3`,
and names what is missing. The disk needs `mke2fs` and `debugfs` (e2fsprogs). `./build.sh --local` uses the clones of these
repositories next to this directory instead of fetching them.

What appears, from a run on arm64, without the kernel's own messages in
the middle and most of the test programs' lines:

```text
[pharo] 7480 functions translated in 13 s; 0 stop at an instruction that could not be, 0 could not be at all and stop when called
[pharo] initrd: 1367040 bytes
[pharo] typed ahead: 128 bytes and the end-of-file key
[pharo] calling start_kernel
Linux version 7.4.0+ (linux@pharo) (Ubuntu clang version 21.1.8 (...), Ubuntu LLD 21.1.8) #1 Fri Jan  1 08:25:48 UTC 2027
...
Run /init as init process
init: hello from user space
init: argument /init
init: environment HOME=/
init: environment TERM=linux
init: lines printed 3
hello from /hello: printf works, 0 arguments, 40 + 2 = 42
tests: /hello exited with 0
...
spawn: process 18 made 19, which exited with 3 and left 2 in memory
spawn: process 20 was started by vfork and execve
spawn: 20 exited with 5
spawn: process 21 was started by posix_spawn
spawn: 21 exited with 6
tests: /spawn exited with 0
fork: the child saw 101 110 child c and exited with 7
fork: the parent still has 1 10 parent p
fork: process 24 was started by fork and execve
fork: 24 exited with 5
fork: a child of a child: 41
fork: 8 children at once, 0 wrong, the parent has 1
fork: 200 children one after the other, 0 wrong
tests: /fork exited with 0
fault[237]: segfault at 7ffffff0 in read_there
fault: read ended with signal 11 (Segmentation fault)
fault[238]: segfault at 7ffffff0 in write_there
fault: write ended with signal 11 (Segmentation fault)
fault[239]: segfault at 7ffffff0 in call_there
fault: call ended with signal 11 (Segmentation fault)
fault[240]: segfault at 7ffffff0 in do_it
fault: copy ended with signal 11 (Segmentation fault)
fault[241]: segfault at ffffffbd in use_up_the_stack
fault: stack ended with signal 11 (Segmentation fault)
fault[242]: division by zero at 0 in do_it
fault: divide ended with signal 8 (Arithmetic exception)
fault[243]: no such code at 0 in do_it
fault: trap ended with signal 4 (Illegal instruction)
fault[244]: segfault at 7ffffff0 in write_there
fault[245]: segfault at 7ffffff0 in write_there
fault[247]: segfault at 7ffffff0 in __restore_sigs
fault: ignoring the signal: 11, blocking it: 11, a handler that fails: 11, one that is not there: 11
fault: a handler left 100 times, signal 11, code 1, address as used
fault: a call to nowhere, handler call 101, signal 11, address as used
fault: a division by zero, handler call 102, signal 8, code 1
fault: after 1 call of a handler that maps memory, 1234 is there
fault: write from there: -1, Bad address
fault: read to there: -1, Bad address
fault: open with a name there: -1, Bad address
fault: write from a null pointer: -1, Bad address
fault: the process beside them went on and exited with 0
tests: /fault exited with 0
alarm: looping without a system call
alarm: signal 14 ended the loop after some rounds
tests: /alarm exited with 0
echo: type a line
echo: read "a line for the echo", 19 characters
tests: /echo exited with 0
shell: hello from a script that /bin/sh runs
1             4             cpuinfo       kmsg          sys
10            5             devices       loadavg       thread-self
11            6             driver        maps          timer_list
12            7             execdomains   meminfo       tty
13            8             filesystems   misc          uptime
14            9             fs            mounts        version
2             buddyinfo     interrupts    pagetypeinfo  vmstat
250           bus           iomem         self          zoneinfo
252           cmdline       ioports       softirqs
3             consoles      irq           stat
shell: a pipe found meminfo 1 time
shell: this is Linux 7.4.0+ on pharo
shell: done
tests: /shell exited with 0
forks: hello from a script that /bin/ash runs
forks: a subshell has child
forks: and the shell still has parent
forks: a pipe counted 1 bin
forks: / is where a subshell behind a pipe went
forks: this is Linux on pharo
forks: from a child of a child in the background
forks: a background child exited with 3
forks: the other one with 0
forks: 200 of 200 children exited with 0
forks: read three two one in a loop behind a pipe
forks: done
tests: /forks exited with 0
fault[480]: segfault at 7ffffff0 in read_there
Segmentation fault
faults: read ended with 139
fault[481]: segfault at 7ffffff0 in write_there
Segmentation fault
faults: write ended with 139
fault[482]: segfault at 7ffffff0 in call_there
Segmentation fault
faults: call ended with 139
fault[484]: segfault at 7ffffff0 in read_there
Segmentation fault
faults: in a pipe, and the shell goes on
fault[487]: segfault at 7ffffff0 in write_there
Segmentation fault
faults: a subshell went on after one and exited with 4
faults: the process in the background exited with 0
faults: done
tests: /faults exited with 0


BusyBox v1.38.0 (...) hush - the humble shell

/ # typed at the prompt
/ # fault[489]: segfault at 7ffffff0 in write_there
/ # the prompt is back, and it ended with 139
/ # Linux pharo
/ # 1             4             cpuinfo       kmsg          sys
...
/ # tests: /bin/sh exited with 0
tests: 14 programs, 0 failed
Kernel panic - not syncing: Attempted to kill init! exitcode=0x00000000

[pharo] stopped: LPMachineError: task 1: LPKernelPanic: Attempted to kill init! exitcode=0x00000000
[pharo]   in pharo_host_panic
...

found:   Linux version
...
found:   tests: 14 programs, 0 failed
```

The lines that start with `init:` are printed by a program: the small
[`/init`](tools/user/init.c) that `build.sh` compiles and packs into the
initramfs. When it is done it becomes [`/tests`](tools/user/tests.c) with
`execve`, which starts the other programs of [tools/user](tools/user) one
after the other as child processes: programs that use the C library
([musl-pharo](https://github.com/linux-pharo/musl-pharo)) for `printf`,
signal handlers, `setjmp`, `vfork`, wild pointers that end only their own
process and a line read from the console, then
[a script](tools/user/shell.sh) that the shell of
[busybox](https://busybox.net/) runs, and that shell at its prompt, where
the lines of [`typed.txt`](tools/user/typed.txt) were typed ahead. `ls
/proc` is the list of the kernel's own files. When the last one has
ended, `/tests` exits, and a kernel whose init exits panics; the panic is
handed to the image, which ends the run. The script ends with success when
the log contains the lines of
[`tools/boot/expected-lines.txt`](tools/boot/expected-lines.txt), and the
[boot workflow](.github/workflows/boot.yml) runs the same on x86_64 and
arm64 whenever the code changes, so a change that stops the kernel earlier
is noticed.

To type into a shell yourself, start the kernel from a terminal with
`-- /bin/ash` ([tools/user](tools/user/README.md#under-the-kernel)).

## Repositories

| Repository | What it holds | State |
|---|---|---|
| linux-pharo/linux-pharo (this one) | The documentation (`docs/`) and its site (`site/`), the Pharo side of the kernel and of user programs (`src/`), the script that fetches, builds and boots everything (`build.sh`, `versions.lock`), scripts that need several repositories (`tools/`) and checks (`checks/`). MIT | Boots the kernel to a shell |
| [linux-pharo/linux](https://github.com/linux-pharo/linux) | Fork of [torvalds/linux](https://github.com/torvalds/linux) with `arch/pharo`, on its branch `pharo-7.4`. GPL-2.0 | Tasks, interrupts, the clock, the console, system calls, signals, processes with `fork`, a network device |
| [linux-pharo/llvm2pharo](https://github.com/linux-pharo/llvm2pharo) | The translator from LLVM IR to Pharo methods. MIT | Translates the whole kernel and the programs that run on it |
| [linux-pharo/pharo-vm](https://github.com/linux-pharo/pharo-vm) | Fork of [pharo-project/pharo-vm](https://github.com/pharo-project/pharo-vm). The changes are on its branch [`linux-pharo`](https://github.com/linux-pharo/pharo-vm/tree/linux-pharo), rebased onto upstream. MIT | Eleven commits; built VMs are in its releases |
| [linux-pharo/musl-pharo](https://github.com/linux-pharo/musl-pharo) | The C library musl with a port to this machine, on its branch `pharo`. MIT | Programs with `printf`, signals, `setjmp`, `fork`, POSIX threads |
| [linux-pharo/mininet-pharo](https://github.com/linux-pharo/mininet-pharo) | A switch and small networks in a Pharo image. Needs no Linux. MIT | Used by [tools/network](tools/network) |
| [linux-pharo/gns3-pharo](https://github.com/linux-pharo/gns3-pharo) | Networks as projects, with cables that lead to QEMU. MIT | Used by [tools/network](tools/network) |
| [linux-pharo/p4-pharo](https://github.com/linux-pharo/p4-pharo) | P4 programs as Pharo classes, for the switch. MIT | Not fetched by `build.sh` |

busybox is used unchanged, so it has no repository here. How the
repositories are tied together is in
[decision 0008](docs/decisions/0008-four-repositories.md). What spans
repositories lives here, and what one repository uses stays there, so that
each can be used alone
([decision 0013](docs/decisions/0013-shared-tooling-lives-in-the-entry-repository.md)).
Builds and tests run on GitHub Actions, large one-off jobs on rented
compute, and only small checks locally
([decision 0014](docs/decisions/0014-where-heavy-work-runs.md)).

The project is developed on Pharo 15, the version under development, with a
pinned image build ([decision 0012](docs/decisions/0012-build-on-pharo-15.md)).
The numbers of the first day (2026-12-31) were taken on Pharo 14.

## Map of the documentation

The same pages can be read as a site with search:
<https://linux-pharo.github.io/>.

| Where | What |
|---|---|
| [docs/design/](docs/design/README.md) | The design. Start with the [overview](docs/design/overview.md). Every statement is marked as checked against a source or as not verified |
| [docs/decisions/](docs/decisions/README.md) | One record per decision: date, reasons, options not taken, when to turn back |
| [skills/debugging/](skills/debugging/SKILL.md) | How to debug the kernel like an ordinary program: count, stop, watch and replace its functions while it runs. Agents can read it as a skill |
| [docs/log.md](docs/log.md) | Dated notes per repository, including the turns the project took and what failed |
| [docs/measurements.md](docs/measurements.md) | The numbers, and how each was measured |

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

MIT for what is written in this repository; see [LICENSE](LICENSE). What is
compiled together with files of the kernel, in `checks/kernel-lib`, is
GPL-2.0-only. The kernel fork is GPL-2.0, as the kernel is.

## Trademarks and affiliation

Linux® is the registered trademark of Linus Torvalds in the U.S. and other
countries. Pharo is the language and environment developed by the
[Pharo](https://pharo.org/) community. linux-pharo is an independent project.
It is not affiliated with, sponsored by or endorsed by Linus Torvalds, the
Linux Foundation, the Pharo Consortium or the Pharo project.
