# 0021 User programs as method files: the base is added where a variable is used

- Date: 2027-01-01
- Status: Working plan, option 1; built and measured on 2027-01-01
  ([below](#what-was-built))
- Decided by: two independent reviews that agreed (the maintainer delegates
  choices of this kind to them); proposed when the kernel first booted in
  the run image and stopped at its init

## Context

[0017](0017-executables-are-loaded-by-the-image.md) says what an executable
is to be in the end: a method file whose code does not depend on where the
program's variables are. What runs today is the form 0017 allows until
then: `/init` is LLVM bitcode, and the image translates it when the kernel
starts it, with the address the kernel chose written into the methods.

Two things were measured since ([images.md](../design/images.md#measured)):

- The kernel boots in the run image, the minimal Pharo image without
  translator, FFI or LLVM, in 0.13 s instead of 20 s. It stops where it is
  asked to load `/init`: nothing there can read bitcode.
- Translating costs 2.7 ms for a function (18.7 s for the 6,878 of the
  kernel), loading a method file 0.12 to 0.17 ms (0.84 to 1.14 s for the
  same). A translated class serves one address: the same program started
  where another copy already runs is translated again.

A shell starts the same binary for almost every command. The busybox
that is being brought up for this port (a shell and a few commands) is
386 kB of bitcode with 620 functions. Taking the kernel's times in
proportion to the size of the bitcode, translating it takes about 2.4 s
and loading it as a method file 0.11 to 0.15 s. A start at a new address
costs the first in the tool image, and cannot happen at all in the run
image.

The question of this record is how the code of a program gets to know
where its variables are. There are three ways, and they differ in where
the cost falls.

## Options

### 1. The base is a variable of the running program, added at each use

The translator forms the address of a variable as "base plus offset",
where the base is an instance variable of the object that runs the program
and the offset is a constant in the method. One class serves every process
of a program, wherever its variables are. The method file gets the kind
that 0016 set aside (kind 1): the methods, the initial data, and a list of
the words in that data that hold addresses and must be adjusted when the
data is copied to a process.

- Speed while running: measured, and not different from today's within
  what the measurement can tell ([below](#the-addition-measured)). In the
  first program with a C library (`hello` with musl) 92 of 4,067
  instructions name a variable, 2.3%; in that busybox 989 of 34,270, 2.9%.
  Each of them gets one more push and one more addition of small integers,
  which the JIT compiles inline.
- Speed of a start: copy the data, adjust the listed words, make one
  object. Nothing is translated and nothing is loaded after the first
  start, and what the JIT compiled stays valid.
- Size: a method file is about as large as its bitcode (2.7 MB and 3.0 MB
  for the kernel), so `hello` would be near 45 kB. The list of addresses in
  the data adds 4 bytes for each.
- What has to be written: the addressing in the translator, the list of
  addresses in the data, kind 1 in the writer and the loader, and
  `LPProgramLoader` answering for a method file what it answers for
  bitcode. The kernel's side does not change (0017).
- It also takes the repeated translating out of the tool image, where
  bitcode stays executable: one class per file there as well.

### 2. The base is added when the program is loaded

The methods keep absolute addresses, as today. The file lists which
literals of which methods are addresses, and the loader makes the methods
of a process with the base already added.

- Speed while running: exactly today's.
- Speed of a start: every method of the program is made again for every
  process at a new address: 0.11 to 0.15 s for that busybox by today's
  loader, at every command of a shell that does not find its last address
  free. What the JIT compiled is lost each time.
- Size in memory: one set of methods for every process that is alive.
- What has to be written: the list of literals, a loader that adjusts
  them, and a translator that keeps every address in a literal (the
  bytecode builder may put a small number into the bytecode itself).

### 3. The translator stays in the image that runs

No new format: the image that runs the kernel is the tool image, saved
with the kernel translated, and programs remain bitcode.

- Speed while running: today's. Speed of a start: today's, about 2.4 s
  for that busybox at every new address.
- Size: the image is 64 MB before the kernel is in it, against 13.7 MB,
  and libLLVM has to be on the machine that runs it.
- What has to be written: nothing. It is what CI boots today.

### The addition, measured

A trial of the first step exists (llvm2pharo, branch `relative-data`): a
setting of the module compiler makes the methods add a base, an instance
variable of the machine, to the address of every variable they name, and
the class lists the words of the initial data that hold such addresses.
With it, the tool's two test programs answer every call of the reference
with their variables in place and moved by 64 KiB, and so does the
kernel's `lib/` check, 17,000 calls.

Timed on 2027-01-01 on rented machines with 4 cores and nothing else
running, with the project's VM, on arm64 and on x86_64. Each line is one
start of Pharo that translates and then runs the work eight times (the
`lib/` check: all 17,000 calls on a new machine; `hello`: 2,000 runs of
the program on a stand-in for the kernel, with its output kept in the
image). The smallest of the eight is given, for three turns each, the
turns of the variants taking turns.

| | arm64 | x86_64 |
|---|---|---|
| `lib/` check, addresses in the methods, ms | 279, 276, 278 | 305, 340, 308 |
| `lib/` check, base added, variables in place, ms | 278, 279, 277 | 315, 314, 314 |
| `lib/` check, base added, variables moved by 64 KiB, ms | 279, 283, 277 | 303, 310, 314 |
| `hello`, addresses in the methods, microseconds a run | 70, 70, 70 | 84, 77, 83 |
| `hello`, base added, variables in place, microseconds a run | 66, 71, 72 | 85, 79, 88 |

On arm64 all nine figures of the `lib/` check lie between 276 and 283 ms,
and those of `hello` between 66 and 72 microseconds, with the variant
that adds the base on both sides of the other. On x86_64 the same variant
differs by 11% from one turn to the next, which is more than any
difference between the variants. In the module of the `lib/` check 449 of
16,552 instructions name a variable, 2.7%. The addition costs less than
these machines can show.

## Fork

(This section was written for the plan of 0018. It was replaced by
[0025](0025-a-memory-of-its-own-for-every-process.md): every process has a
memory of its own, and the base is the same number in all of them.)

[0018](0018-fork-without-an-mmu.md) is now a working plan: a `fork` copies
the memory of the process and the two copies are exchanged at the switch,
so that a child runs at the addresses of its parent. A parent and its
child then have the same base, and one class serves both without anything
new. The base differs between processes that were started apart, such as
two commands of a shell running at once, which is the case this record is
about. The two fit together and neither needs the other.

The review of 0018 that disagreed chose addresses relative to a base for
every pointer. That is more than this record does: here only the address
of a variable the program names gets the base, and pointers remain plain
addresses. But what is built here, code that holds no address of its own
data and a base in the running program, is the first part of that road
too, should `fork` ever turn to it.

## Decision

Option 1, in steps that each leave everything working:

1. The translator can form addresses from a base, as a setting of the
   module compiler. Tried and measured, above; the trial is not yet fit
   for the main branch (the addresses in the data are a list kept in the
   class, not yet part of the method file).
2. Bitcode in the tool image uses it: one class per file. This alone ends
   the repeated translating.
3. Kind 1 of the method file, and `build.sh` packs `/init` as one. The run
   image then starts the init, and the comparison of the two images goes
   on past `Run /init as init process`.

Two precautions belong to the first step:

- While translating, count how deep each function stacks its arguments.
  The addition makes a call one deeper, and a call of 15 arguments may then
  not fit into a method. Such a function, and one that names the same
  variable again and again in a loop, adds the base once at its start and
  keeps the sum. One translation of busybox and of the kernel shows how
  many there are.
- The checks run programs with their variables moved, and with nothing
  readable where the variables were compiled for. An address in the data
  that the list missed then stops the program, where it would otherwise
  read the wrong place and say nothing.

## What was built

All three steps, on 2027-01-01, in llvm2pharo and in
[src/LinuxPharo-User](../../src/LinuxPharo-User).

- **The translator.** `L2PModuleCompiler>>relativeData:` makes a program
  that can be placed. The base is the fourth instance variable of the
  machine, `dataBase`, and a method that names a variable pushes it, pushes
  the address the variable was laid out at, and adds. A constant that is a
  difference of two addresses holds the base no times and stays a number.
  Without the setting nothing changes: the kernel has its memory to itself
  and is translated as before. Its method file, 7,465 functions, is the
  same file byte for byte with the translator of before and of after.
- **The addresses in the data.** The class lists the 32-bit words of the
  initial data that hold an address of a variable, and
  `L2PMachine class>>placeDataIn:at:` copies the data to where it is told
  and adds to each of those words how far the data moved. busybox has 49
  such words in 27 kB of data, `hello` has 2.
- **One class per file.** `LPProgramLoader` keeps a class by the bytes of
  the file, and a process is an instance with its own base. The kernel's
  side did not change.
- **Kind 1 of the method file.** The header says how large the data is,
  what alignment it needs and where it was laid out; a section `RELO`
  lists the words that hold addresses. The loader refuses a list that
  points outside the data. The version of the format stayed 1, and files
  of kind 0 are written and read as before.
- **The build.** [`tools/user/method-files.sh`](../../tools/user/method-files.sh)
  turns executables into method files, and `METHOD_FILES=1` packs the
  initramfs with them and boots in the run image
  ([images.md](../design/images.md#an-init-and-a-shell-in-the-run-image)).

The two precautions:

- **How deep a call stacks.** Counted on two builds of busybox 1.38.0 (701
  and 671 functions): no function stopped fitting into a method, one more
  method takes the large frame, and the bytecode grew by 1.1% (236,268 to
  238,975 bytes). No function adds the base once at its start; none had to.
- **A forgotten base shows.** The tool's tests lay both test programs out
  at 1 GiB, an address that the memories of the tests do not have, and run
  two machines of one class in one memory, their variables at 64 KiB and
  at 288 KiB, each making every call of the reference in turn. The same
  goes through a method file of kind 1. Under the kernel a program is
  laid out from 0, so there a forgotten base would read low memory and
  not stop; the check is in the tests, not in the running system.

What it changed was [measured](../measurements.md#programs-as-method-files)
on a quiet arm64 and a quiet x86_64 machine: the first `ls /` of a shell
takes 10 and 14 ms where it took 2.7 and 2.1 s, and a loop of the shell
takes the same time with the base added (ratio 1.003 and 1.000). Only a
loop made of nothing but uses of global variables shows the addition, 8%
and about 18%. Option 2 was therefore not needed.

## If it does not work out

- If the addition at each use costs much more in some program that
  matters than it did in the two that were measured: option 2 for that
  program. The file of option 1 already says where the addresses are,
  so the loader can add the base once instead; the cost moves to the start.
- If the format or the loader holds up the shell: option 3 is what runs
  today and stays. The run image keeps booting the kernel alone, and the
  step is taken up again when the shell runs.
- Bitcode stays executable in the tool image in every case (0017), so no
  program that runs today stops running at any step.

## Open

- How large busybox is once it holds the commands that are wanted.
- Under the kernel a program is laid out from 0. Laying it out at an
  address the kernel's memory does not have, as the tests do, would make a
  forgotten base stop the program there as well; it was not tried.
- The class of a program is found by comparing the whole file (0017). Since
  2027-01-02 that is so only until the kernel can name the file by a few
  numbers
  ([user-space.md](../design/user-space.md#a-file-that-was-started-before)).
