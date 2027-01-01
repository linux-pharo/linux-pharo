# What the kernel can be configured with

The kernel boots with `tinyconfig` and a handful of options
([As built](kernel-port.md#as-built)). This page says what happens when more
is turned on: which features become methods and run as they are, what had
to be repaired, and what is still in the way. Everything here was measured
on 2027-01-01; what is only reasoning says so.

In short:

- **Nothing large is missing.** `/proc`, `/sys`, `epoll`, `futex`, timers,
  ext4 on a RAM disk, pseudo terminals, users, AF_UNIX and TCP over the
  loopback device all work without a change to the translator, the VM or the
  image.
- Even a kernel with the options x86-64 uses by default, 24,986 functions
  with SELinux, netfilter and NFS in it, boots and runs programs.
- What was missing was small and in `arch/pharo`: six commits, among them
  one that let every `nanosleep()` hang.
- Two functions still stop when they get to one instruction, and one
  system call of three in System V IPC fails because of a mistake in
  mainline Linux.

## The table

Each row is one kernel: the configuration the project boots (`base`) with
one [fragment](../../experiments/kernel-features/fragments) on top.
`all` has all of them. `large` has all of them on top of
`arch/x86/configs/x86_64_defconfig`, with modules built in, as far as
Kconfig offers the options on this machine.

"Questions" are those of a small program that runs as the first process
and tries 21 things a user would notice, from `mmap` to a TCP connection
([probe.c](../../experiments/kernel-features/probe.c)). A kernel without a
feature answers its question with an error, so only the rows `all` and
`large` can come near 21.

| Kernel | Adds | Functions | Bitcode MB | Build s | Translate s | Run image MB | To init s | Questions |
|---|---|---|---|---|---|---|---|---|
| `base` | `/proc`, `/proc/sys`, POSIX timers and `#!` are in it already | 7,468 | 3.3 | 54 | 21 | 14.0 | 0.23 | 6 |
| `tmpfs` | tmpfs, devtmpfs | 7,482 | 3.3 | 56 | 21 | 14.0 | 0.24 | 7 |
| `ptys` | Pseudo terminals | 7,508 | 3.3 | 42 | 15 | 14.1 | 0.20 | 7 |
| `multiuser` | Users and groups | 7,510 | 3.3 | 42 | 15 | 14.1 | 0.20 | 7 |
| `sysvipc` | System V semaphores, messages, shared memory | 7,580 | 3.3 | 43 | 15 | 14.1 | 0.20 | 6, see [below](#shmat) |
| `printk` | Times in the log, `BUG()`, kallsyms, SysRq, dynamic debug, hung tasks | 7,617 | 3.6 | 55 | 20 | 14.3 | 0.24 | 6 |
| `sysfs` | `/sys` | 7,734 | 3.4 | 55 | 21 | 14.2 | 0.24 | 7 |
| `events` | High resolution timers, `futex`, `epoll`, `eventfd`, `signalfd`, `timerfd`, inotify, file locks, AIO | 7,853 | 3.5 | 60 | 23 | 14.3 | 0.26 | 12 |
| `block` | Block layer, RAM disk, loop device, ext2, ext4 | 9,757 | 4.9 | 69 | 32 | 16.1 | 0.28 | 9 |
| `scripts` | cgroups, loop device, FAT, ISO 9660, overlayfs, keys, RTC | 9,769 | 4.5 | 74 | 28 | 15.8 | 0.27 | 6 |
| `net` | Sockets, AF_UNIX, AF_PACKET, IPv4, loopback | 11,696 | 5.8 | 85 | 38 | 17.2 | 0.29 | 8 |
| `all` | Everything above | 16,359 | 9.6 | 113 | 59 | 21.3 | 0.63 | 20 |
| `large` | The options of x86-64 and everything above | 24,986 | 17.6 | 201 | 109 | 30.8 | 1.56 | 20 |

The same for every row: every kernel boots, starts `/init` and the program
after it, and ends because the program exits, never at an error. No
function is left out as a whole. No symbol is undefined. Functions that
stop at an instruction: none, except one in `net` and `all`, and two in
`large` ([below](#two-instructions)). Warnings of the compiler: none,
except one in `net`, `all` and `large`: a format in `net/core/skbuff.c`
expects the difference of two pointers to be an `int`, as on every other
32-bit machine; for the borrowed triple it is a `long` of the same size.
It is harmless.

Rented machine: Linux aarch64, 8 cores, Debian 13, clang 21.1.8. Kernel:
the branch `kernel-features` (six commits on top of `fea0f8268`),
llvm2pharo `0cff7ad`, VM release `linux-pharo-20270101-884efbe`, 128 MiB of
linear memory. One run each; two rows made on different machines of that
kind differ by a third in seconds. "To init" is from the call of
`start_kernel` to `Run /init`, in the tool image, with the disk images for
the block layer in the initramfs (3.5 MB). "Run image" is the minimal image
with the kernel in it ([images.md](images.md)).

The shell works on `all` too: `KERNEL_FEATURES=all ./build.sh` boots that
kernel with the usual 64 MiB, ran the eight programs there were then, busybox among them,
and found every expected line.

To repeat a row:

```sh
./build.sh fetch
LLVM2PHARO=work/llvm2pharo MUSL=work/musl-pharo PHARO_VM=work/vm/pharo \
    experiments/kernel-features/run.sh work/linux work/features all
```

## What had to be repaired

All of it in `arch/pharo`, one commit each on the branch `kernel-features`:

| What was seen | Why | Repair |
|---|---|---|
| With high resolution timers the first `nanosleep()` never returned | In v7.4 the timer interrupt leaves arming the timer again to the generic interrupt entry (`CONFIG_HRTIMER_REARM_DEFERRED`), and interrupts here are plain calls that do not pass it | `pharo_do_irq()` arms it |
| `CONFIG_SECURITY` found no security module, dynamic debug an empty table | Their tables had no line in `vmlinux.sections`, so start and end were both 0 | The tables of optional features are listed |
| HMAC-SHA256 was undefined | `-D__DISABLE_EXPORTS` also tells `lib/crypto/sha256.c` that it is part of a boot loader | `linux/export.h` knows `CONFIG_PHARO`; the flag is gone |
| The seven tables of kallsyms were undefined | A second round of the linker makes them, and there is no linker | Empty tables. Function pointers are printed as numbers |
| `is_valid_bugaddr` was undefined | `CONFIG_GENERIC_BUG` says that `BUG()` is a trap instruction | Not selected |
| A warning from `fs/sysfs/group.c` during boot | The CPU was not registered as a device | `GENERIC_CPU_DEVICES` |

`show_interrupts` was undefined as well, and reading `/proc/interrupts`
stopped the kernel; the shell's work had repaired that in the meantime.

## What is still in the way

### Two instructions

- **`indirectbr`**, a jump to an address taken from a table, in
  `___bpf_prog_run`: the interpreter of BPF programs, which `net` brings.
  Nothing in the questions gets there. Socket filters do, so programs
  like `tcpdump` and many DHCP clients would stop it (reasoning).
- **A store of 24 bits**, in `__sys_setsockopt` of `large`: clang clears
  three bytes at once. It is on the path of one option; the others were
  not affected.

Both belong in the translator: the first is a `switch` over the blocks the
instruction lists, the second a store of 16 and one of 8 bits.

### shmat

`shmat()` fails with `ENODEV`. `mm/nommu.c` asks a file how it can be
mapped (`f_op->mmap_capabilities`); `ipc/shm.c` does not answer, and is
taken for a regular file that can only be copied. The code around it is
written for machines without an MMU, so this looks like a mistake in
mainline and not like a limit. Twelve lines in `ipc/shm.c` repair it here:
with them `sysvipc` answers its question. That commit is on a branch of its
own, `shm-without-mmu`, because it belongs upstream. Whether other
architectures without an MMU fail in the same way was not tried.

This was measured before every process had a memory of its own. Memory shared
between processes is refused since then
([decision 0025](../decisions/0025-a-memory-of-its-own-for-every-process.md#what-is-lost)),
so the repair alone is not enough any more.

### What Kconfig does not offer

| Option | Why not | Does it matter? |
|---|---|---|
| `SHMEM`, `TMPFS` | Need an MMU | Little: without them the kernel serves the name `tmpfs` with ramfs, and the question passes. There is no size limit |
| `SECCOMP` | `arch/pharo` does not select `HAVE_ARCH_SECCOMP` | Not before container tools |
| `RSEQ` | Needs `HAVE_RSEQ`, a hook at the return to user code | No |
| Modules | Off by design | No |
| Everything that needs `HAS_IOMEM`: PCI, USB, graphics, sound cards | There is no such hardware | No. `VIRTIO` itself is offered |

Objects that are assembler and only include a file (`.incbin`) cannot be
bitcode: `CONFIG_IKCONFIG` (`/proc/config.gz`), built-in certificates and
device trees. They are the only files of the kernel that did not compile,
in any configuration: with `allyesconfig`, about 3,800 options, every C
file that Kconfig offers here becomes bitcode.

## Everything Kconfig offers

`allyesconfig` without tests and instrumentation
([yes.config](../../experiments/kernel-features/yes.config)) is of no use
as a system. It shows what the translator will meet. The kernel is one
module of 116 MB (without debug information) with 107,338 functions, and
nothing in it is undefined but two symbols around a table of constructors
that is empty here. llvm2pharo `0cff7ad` translated it in 706 seconds.

**107,275 functions, 99.94%, are translated whole.** 54 stop when they get
to one instruction, 9 are left out:

| What | Functions | Where |
|---|---|---|
| Loads and stores of 24, 48 and 56 bits | 35 | 17 in nftables, 6 in BPF, 4 in landlock, 4 in the `amt` tunnel, `do_sock_setsockopt`, `tls_setsockopt`, two drivers |
| `llvm.usub.with.overflow` | 14 | Elliptic curves, AF_XDP, one in ksmbd |
| `indirectbr` | 1 | The BPF interpreter |
| An indirect call of a function with variable arguments | 1 | `print_bpf_insn` |
| `llvm.is.constant`, `insertvalue`, `sext` of a pointer | 3 | `jent_read_entropy`, `smb_acl_sec_desc_scratch_len`, `load` |
| A jump further than 32,767 bytes of bytecode | 4 | Three of zstd's compressor, `nf_tables_commit` |
| A stack that is too deep | 4 | `ZSTD_compressSuperBlock` and three of Ceph's `crush_*` |
| An array of more than 127 temporaries | 1 | `hideep_update_fw` |

The first two rows are small additions to the translator and are 49 of the
63.

It boots, too: after 1.5 seconds it was running the locking tests that the
options had started, and was stopped there by the clock.
`CONFIG_DEBUG_NOTIFIERS` is one option not to turn on: it asks whether a
function pointer lies in the code of the kernel, and here it never does.

## In which order to turn things on

1. **`all` is the second configuration** (`KERNEL_FEATURES=all`), instead
   of one feature after the other. It was expected that each step would bring its
   own gaps; it did not. What `all` costs over `base` is 1 minute of
   building, 40 seconds of translating, 7 MB of image and 0.4 seconds of
   boot. `base` stays the kernel for quick checks.
2. If it has to be one after the other: `events` first (C libraries and
   most daemons expect `futex` and `epoll`; 385 functions), then `tmpfs`,
   `sysfs`, `ptys`, `multiuser` and `sysvipc` together (none adds more than
   270 functions), then `block`, then `net` and `scripts`.
3. FreeDOS under 8086tiny needs none of this: it reads files and polls the
   terminal (reasoning; [guest-systems.md](guest-systems.md)).
4. For a small distribution `all` is enough on the side of the kernel, as
   far as the questions tell. `fork` is there now
   ([decision 0025](../decisions/0025-a-memory-of-its-own-for-every-process.md));
   this kernel was not tried with it. What it waits for is a disk
   that outlives the kernel: the RAM disk passes the check of the stage "A
   block device" ([plan.md](plan.md#stages)), but what is written to it is
   gone at the end.
5. In the translator, `indirectbr` before the first program that filters
   packets, and the odd widths before nftables.

Names of functions in the kernel's own reports (`%pS`, stack traces,
`/proc/kallsyms`) would need a service of the image that answers the name
for a function pointer. The image has the names; nothing asks for them yet.
