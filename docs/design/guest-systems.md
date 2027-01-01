# Guest systems: other operating systems as demonstrations

FreeDOS, Ubuntu, Arch, Fedora and FreeBSD are not things this project
ports. They are checks of how much user space this Linux carries: each is
an emulator written by others, run as an ordinary process. The stages and
their checks are in the [plan](plan.md#demonstrations). **Nothing on this
page has been tried.** What was read is linked; the rest says "not
verified".

## Why an emulator, not a rebuild

- A distribution is its packages as shipped: x86-64 machine code. Building
  them again from source for this machine, which has no linker and no ELF
  files ([user-space.md](user-space.md#compiling-a-program)), would make a
  new distribution and prove nothing about Ubuntu.
- An emulator is one C program. Making it run exercises what any large
  program needs of the kernel: files, memory, signals, `fork`. That is
  work on the Linux, and it stays useful without the emulator.
- FreeBSD is another kernel. It needs a machine, so it gets an emulated
  one. Translating its kernel as Linux was translated is a different
  project.

## What an emulator has to be here

It has to build for a 32-bit machine, and it has to be an interpreter:
machine code made at run time cannot run where code is methods. It must
not depend on its host protecting pages or on memory shared between
processes
([decision 0025](../decisions/0025-a-memory-of-its-own-for-every-process.md#what-is-lost)).

| Emulator | Emulates | Written in | License | Fits? |
|---|---|---|---|---|
| [8086tiny](https://github.com/adriancable/8086tiny) | A PC XT, whole machine | C, one file of 760 lines | MIT | Yes. No JIT, no `fork`. Its README says it runs "from simple 32-bit MCUs upwards". Its floppy image holds FreeDOS (the image was read). It calls `open`, `read`, `write`, `lseek`, `time`, `ftime`, `localtime`, and SDL only when built with graphics |
| [blink](https://github.com/jart/blink) | x86-64 Linux user space | C11; "330kb in size (150kb with optional features disabled)" | ISC | The candidate. `--disable-jit` exists; without the JIT it is "~10x slower", and without its linear memory, which a 32-bit host cannot offer in full, "~4x slower" (README). `--enable-vfs` is its mode for a `chroot` of a whole distribution. It serves its guest's `fork` by calling the host's. A 32-bit build without an MMU: **not verified** |
| [QEMU, user mode](https://www.qemu.org/docs/master/user/main.html) | Linux user space of many processors | C, large | GPL-2.0 | No. 64-bit guests on 32-bit hosts were removed in 10.0 and 32-bit hosts altogether in 11.0 ([removed features](https://www.qemu.org/docs/master/about/removed-features.html)) |
| [TinyEMU](https://bellard.org/tinyemu/) | RISC-V, whole machine, floating point in software | C | MIT | For FreeBSD, perhaps. Its [readme](https://bellard.org/tinyemu/readme.txt) covers 32-bit hosts; its x86 machine needs KVM and is of no use here. FreeBSD supports riscv64 as [Tier 2](https://www.freebsd.org/platforms/); whether it boots on TinyEMU's machine: **not verified** |
| [Bochs](https://github.com/bochs-emu/Bochs) | A PC up to x86-64, whole machine | C++ | LGPL-2.1 | For FreeBSD, perhaps. It emulates every instruction. C++ has not been put through the translator, and a 32-bit host: **not verified** |

## How fast

All of this is a guess from the figures in [performance.md](performance.md);
no emulator has been timed.

- Translated 32-bit arithmetic runs about 11 times slower than the
  WebAssembly reference, at 2 to 5 ns an operation. An interpreter spends
  some tens of operations on one guest instruction. That gives a few
  million guest instructions a second at best.
- A PC XT did well under a million (from memory, no source read), so
  FreeDOS should feel like the original.
- An emulator of x86-64 computes with 64 bits everywhere. Where 64-bit
  values reach large integers an operation costs 120 to 700 ns
  ([the cliffs](performance.md#the-cliffs)). blink on this machine waits
  for the 64-bit work on the VM
  ([step 4](performance.md#order-and-when-to-step-back)), or is unusably
  slow.
- Starting `bash` is millions of guest instructions: seconds. Booting
  FreeBSD is billions: tens of minutes to hours.
- The first real number is cheap: 8086tiny counts its own instructions.

## FreeDOS without Linux?

Three different things could be meant.

- **8086tiny on the bare machine, no kernel.** It should work (not tried).
  The translator already makes whole programs with a memory of their own, and
  the functions in the table above can be answered in the image, as the
  stand-in kernel answers the [small init](../../tools/user). It shows the
  translator and not Linux,
  which is why it is the fallback and not the stage.
- **FreeDOS's own 8086 code as methods, not interpreted.** Not ahead of
  time: DOS loads programs while it runs, and in real mode code and data
  are the same bytes. At run time, block by block, it is possible in
  principle, because an image can make methods while it runs: a dynamic
  translator whose target is bytecode. That is a project of its own and
  is not planned.
- **FreeDOS's C sources through LLVM.** Not looked into. They are written
  for 16-bit compilers with segmented pointers.

## Not verified

- That blink builds and runs for this machine's 32-bit triple, without
  the JIT and without linear memory, and which system calls it then needs.
- That any whole-machine emulator here can boot FreeBSD, and how long it
  takes.
- Every figure under "How fast".
- The licenses of the guests themselves and of the disk images, which
  matter once an image is put into a build or a release. Until then images
  are fetched, not redistributed.
