# Plan

The order in which the system is built, the check that ends each stage, the
way out when a stage fails, and what has to be measured before certain
choices can be made.

The stages and the measurements are a plan, **not verified** by anything but
the stages marked "Reached". Where the project stands is in the
[README](../../README.md#status) and the [log](../log.md).

## Stages

A stage is finished when its check passes; the next one starts after that.
The VM stages run in parallel with the translator stages. The kernel stages
do not depend on which route produces the methods.

| | Stage | Work | Finished when | If it fails |
|---|---|---|---|---|
| VM | Build the VM ourselves | Build upstream's default branch from source | The built VM starts a Pharo image and evaluates an expression. **Reached** | The workaround in [vm-changes.md](vm-changes.md#building-the-vm) |
| VM | Add one thing | One change on the `linux-pharo` branch; rebuild | Numbers before and after exist, and an image starts. **Reached** for the JIT literal limit | Drop the commit |
| Translator | Translate one function | Small C functions (a loop, a pointer to a struct, function pointers, 64-bit arithmetic) become methods and are called | 1,000 inputs each agree with the reference run. **Reached** for return values | Remove phi and `switch` with LLVM passes first; assemble bytes directly where the assembler cannot |
| Translator | Translate part of `lib/` | Self-contained kernel code: strings, sorting, CRC, `vsnprintf` | Same inputs, same results as the reference. An unknown instruction stops the tool with its name. **Reached**: 19 files, 262 functions, 17 driver functions with 1,000 inputs each ([checks/kernel-lib](../../checks/kernel-lib)); one function with 128-bit integers is left out | Let large integers handle 64-bit values and get it right first; look at speed afterwards |
| Translator | Count the whole kernel | Compile the kernel to bitcode and put all of it through the tool, without running it. Count functions, instruction kinds, intrinsics, module-level assembly, sections | Every function becomes a method **Reached**: all 9,751 functions of the linked Linux/Wasm kernel become methods, and all 6,193 of the mainline kernel with `arch/pharo`; none exceeds the frame; 316 methods of the former exceed 60 literals and one exceeds 255 ([tools/kernel-bitcode](../../tools/kernel-bitcode)). The functions that exceed a limit (63 temporaries, frame of 56, 15 arguments, 60 literals) are listed by number and name | Handle them as in [translation.md](translation.md#staying-inside-the-method-limits). If the kernel cannot be compiled to bitcode, borrow the tree and build of Linux/Wasm |
| Translator | Lay out vmlinux | Place globals by section in linear memory; create the boundary symbols; fill in initial values that are addresses | The initcall table and the exception table can be walked inside the image and their counts are right | Layout by wasm-ld, then translation from wasm ([translation.md](translation.md#layout-the-translator-as-linker)) |
| Kernel | First `printk` | The skeleton of `arch/pharo` (configuration, entry, `setup_arch`, console); call `start_kernel` | A line starting with "Linux version" appears on Pharo's standard output. **Reached**, and checked on every change by `build.sh` and the [boot workflow](../../.github/workflows/boot.yml) | Look at where it stopped in the Pharo debugger |
| Kernel | To the end of the initcalls | Memory, interrupt flags, clock, task switching, idle | The boot log reaches the search for an init (and the panic that says none was found) | Too slow: cut the configuration down to tinyconfig. Interrupts do not arrive: use the first of the designs in [kernel-port.md](kernel-port.md#delivering-interrupts) |
| Kernel | A small init runs | Initramfs, loading an executable, system call entry, an `/init` without libc | `/init` prints and exits, and the kernel logs that. **Reached** ([user-space.md](user-space.md)) | If loading at `execve` fails, assemble the program's methods at build time and keep them in the image |
| Kernel | A busybox shell | musl and busybox, `vfork`, signals, console input | `ls /proc` prints in the shell. **Reached** with busybox 1.38.0, unchanged, and its `hush` shell, from a script and from lines typed at the prompt; checked on every change by `build.sh` ([user-space.md](user-space.md)) | If `vfork` cannot be built, fall back to `clone` as Linux/Wasm does |
| Kernel | A block device | A small synchronous driver | An ext4 image mounts and can be read. With the RAM disk of Linux as the device it does, and can be written ([kernel-features.md](kernel-features.md)); a disk that outlives the kernel is not there | Move towards virtio |

The first week was planned as: the two VM stages, the first two translator
stages, and the first five measurements below. No kernel-side code is
written during the first weeks. If `arch/pharo` were
written before the translator and the representation of memory have settled,
the shape of the services it asks of Pharo would have to change afterwards.

What gets implemented in the translator is decided by counting, not by
guessing: once the kernel compiles to bitcode, its instructions, intrinsics
and types are counted and implemented in order of frequency
([decision 0004](../decisions/0004-scope-is-what-linux-needs.md)).

## After the shell

What this project produces is a Linux: `arch/pharo`, the translator and the
changes to the VM. The stages after the shell are of three kinds. The
**main road** makes that Linux carry more of an ordinary user space. The
**demonstrations** run existing emulators on it, to show how much it
carries; they are yardsticks, and no development is done for their sake
alone. The third kind makes **one Pharo** use all of a large machine. Everything in this section is a plan, **not verified**: none of it
has been tried. The reasons and the candidates are in
[guest-systems.md](guest-systems.md).

### The main road

| Stage | Finished when | Needs | Biggest worry | If it fails |
|---|---|---|---|---|
| A busybox shell | `ls /proc` prints in the shell (the row above) | musl; `vfork`; signals; console input; busybox configured for a kernel without an MMU (its `hush` shell) | Whether a copied chain of contexts runs under the real kernel. On a stand-in it does, with methods the JIT compiled ([experiments/fork-copy](../../experiments/fork-copy)) | `clone` as Linux/Wasm does |
| `fork` | A program forks, the child changes a variable and exits, and the parent still reads the old value; then busybox `ash`, which needs `fork`, prints the output of `(cd /; pwd) \| cat`. **Reached**, on arm64 and x86-64, by giving every process a memory of its own ([decision 0025](../decisions/0025-a-memory-of-its-own-for-every-process.md)): [`fork.c`](../../tools/user/fork.c) and [`forks.sh`](../../tools/user/forks.sh) run in every boot | [Decision 0018](../decisions/0018-fork-without-an-mmu.md); the copy of a chain of contexts | The time spent copying memory when a parent and its child both keep running | Stay with `vfork`: only programs written for a kernel without an MMU run, and the next stage shrinks to those |
| A small musl distribution | A root file system in the shape of Alpine (musl, busybox with `ash`, an init with shell scripts, a few packages), built for this machine from unchanged sources, boots from the block device to a login prompt through its own init scripts | `fork`; the block device; one class per program shared by its processes ([0017](../decisions/0017-executables-are-loaded-by-the-image.md)); a way to build packages to bitcode | Build systems of packages expect a linker and ELF files, and here there is neither ([user-space.md](user-space.md#compiling-a-program)). How many packages build without patches is not known | A fixed set of programs built by hand in the initramfs, without a package manager |

### Demonstrations

Each runs an emulator, written by others, as an ordinary process of this
Linux. A demonstration is reached when the line below appears; it is
allowed to be slow.

| Demonstration | Finished when | Needs | Biggest worry | If it fails |
|---|---|---|---|---|
| FreeDOS | Under [8086tiny](https://github.com/adriancable/8086tiny), started from the busybox shell, FreeDOS shows `A:\>` and `dir` lists the floppy | The busybox shell stage, and a terminal in raw mode. No `fork`. 8086tiny is one C file of 760 lines and is built without graphics | Keyboard input: the emulator polls standard input and expects a read to return at once when no key was pressed (its start script sets the terminal to `raw min 0`) | Feed the keys from a file; or run 8086tiny on the bare machine without Linux, which shows the translator and not the kernel |
| Ubuntu, Arch, Fedora | In a `chroot` of the distribution's unchanged x86-64 root file system, under a user-space emulator of x86-64, `bash` prints the first line of `/etc/os-release` through a pipe. One check per distribution | `fork`; the block device; an emulator that is an interpreter and builds for a 32-bit machine without an MMU ([blink](https://github.com/jart/blink) is the candidate); 64-bit arithmetic that does not fall off a [cliff](performance.md#the-cliffs) | What the emulator asks of its host that this kernel does not have (`mmap` at a fixed address, `mprotect`, signals for faults), and speed | A statically linked x86-64 program under the emulator first; then the x86-64 Alpine root, which is smaller |
| FreeBSD | FreeBSD, another kernel and not a Linux distribution, prints `login:` on the serial console of an emulator of a whole machine | An emulator of a whole machine that is an interpreter written in C; a disk image on the block device; a kernel memory several times the guest's | Time: a boot is billions of guest instructions, each of them many translated operations. And no candidate has been tried or even chosen | Stop at the guest kernel's first boot messages, and say so |

The order is: the shell, FreeDOS (it needs nothing more), `fork`, the small
distribution, the three distributions, FreeBSD.

### One Pharo on a large machine

The aim: one Pharo process uses all of a large machine, and the Linux in it
carries a Kubernetes cluster. Many Pharo processes side by side, each a node,
would use the machine too, but Pharo itself would stay as it is. The goal is
**one VM with one heap**, whose threads run Smalltalk at the same time. That
also helps people who never start this Linux.

Three limits stand in the way:

- **One processor.** The VM runs Smalltalk on one thread, so this Linux has
  one processor ([machine.md](machine.md)), however many the machine has.
- **4 GiB.** An address is 32 bits, so the kernel and each process can have
  at most 4 GiB.
- **Speed.** See below.

**How slow is it?** "About ten times slower than native code" is the number of
one loop of arithmetic
([measurements](../measurements.md#on-a-quiet-machine-with-another-processor)).
It does not say how fast a real program is. These are the times of real
programs with the VM and the sizes of `tools/boot/run.sh`
([measurements](../measurements.md#the-sizes-of-the-vm-and-the-kernel)):

| Program | arm64 | x86_64 |
|---|---|---|
| A shell loop, 10,000 rounds | 162 ms | 169 ms |
| `grep -c` in about 0.3 MB of text | 190 ms | 153 ms |
| `/bin/true`, started 100 times | 196 ms | 213 ms |
| From the start to the shell's prompt, translating busybox on the way | 2.5 s | 2.3 s |
| TinyCC compiles Linux 2.4.26 | 28.1 and 28.9 s | 25.4 and 25.7 s |

Only TinyCC was also timed outside of Pharo, on the same machines: inside, it
was 10 to 11 times slower
([measurements](../measurements.md#a-kernel-compiled-inside)). The VM and the
sizes used since then take 8 to 10% off its time. For the other programs there
is no such comparison yet.

A [k3s](https://docs.k3s.io/reference/resource-profiling) server with a small
workload takes 6% of a core of a server processor and 1.6 GB. If it were ten
times slower here, it would need more than half of one processor. It is
written in Go, and how slow a program in Go would be is not known.

**Where it stands.** Two threads of one VM take turns: they hand one lock to
each other, and only the thread that holds it runs. They do **not** run at the
same time yet. Eight tests passed with each of seven difficult ways to hand
the lock over, on arm64 and on x86-64; in one run it changed hands up to 1.02
million times. This VM is not published yet. The VM in `versions.lock` has one
thread for Smalltalk.

| Stage | Finished when | Needs | Biggest worry | If it fails |
|---|---|---|---|---|
| Two threads take turns | The tests of the Pharo image pass with two threads, and one thread alone is not clearly slower than before | The VM's state split into what belongs to the whole VM and what belongs to one thread. Today it is global variables of the C code | A piece of state that was missed: the signal handlers, the timer and the JIT's code zone all assume one thread | Find the piece with the tests; the released VM stays in use |
| Two threads at the same time, without the JIT | Two threads do clearly more work in the same time than one. The factor is measured and published | Room for new objects for each thread; a garbage collection that stops all threads first | The heap: two threads that fight over it gain nothing | An object memory for each processor (below) |
| The same with the JIT | The same check with compiled methods | A safe way to change machine code that another thread may be running | How often all threads have to stop | The JIT on one thread only |
| Two processors for Linux | One Pharo process boots this Linux with `nproc` printing 2, and two busy programs finish in clearly less than twice the time of one | The stages above; instructions that are atomic across threads; `SMP` in `arch/pharo` | The image's side of the kernel, which assumes that one task runs at a time | Several Pharo processes that map the same linear memory: the same Linux, but not one Pharo |
| More than 4 GiB | A program in this Linux fills and checks 8 GiB | Pointers of 64 bits in the translator and the kernel. An address stays far below 2^60, so it is still a SmallInteger | How much slower the code becomes when every pointer is a 64-bit value ([the cliffs](performance.md#the-cliffs)) | Stay with 4 GiB for the kernel and for each process |
| Kubernetes, pods first | `kubectl get nodes` lists this Linux as ready and `kubectl logs` prints what a busybox pod wrote. The control plane runs on an ordinary Linux | `fork` and a network device, which are there; a way from the switch in the image to the network outside; a small agent beside Pharo that speaks to the cluster for it ([Virtual Kubelet](https://github.com/virtual-kubelet/virtual-kubelet) is the candidate). Images of containers hold machine code, so a pod runs only programs translated beforehand | Keeping pods apart. A program cannot reach the memory of another one, but control groups and namespaces were not tried for this | One pod at a time |
| Kubernetes, all of it | A Kubernetes API server that runs in the same Pharo answers `kubectl get nodes` | The stages above; threads; control groups and namespaces; programs in Go as methods. Go does not go through LLVM; its compiler has a [WebAssembly output](https://go.dev/wiki/WebAssembly), without threads | Go: its runtime expects threads and a large address space, and its machine code cannot run here | Stop at the stage before, which needs no program in Go inside Pharo |

One heap means that every Smalltalk program can use the threads, as with
[RoarVM](https://stefan-marr.de/2010/11/roarvm-the-manycore-squeakvm/). It also
means changes to the garbage collector and the JIT.

The way back is an object memory for each processor, where only the linear
memory of the Linux is shared. Ordinary objects then do not cross from one
processor to another. That is enough for the Linux: its processors share
bytes, and a translated method computes with SmallIntegers. It would not help
other Smalltalk programs.

## What to measure

Numbers that choices depend on. Rough first values for some of them are in
[measurements](../measurements.md); none of those is good enough to decide
with.

| Measurement | How | Decides |
|---|---|---|
| Memory access | Loops assembled with `OCIRBuilder`: 8, 16, 32, 64-bit reads and writes on `ByteArray` and `ExternalAddress`, 100,000,000 each, minus the empty loop | Where linear memory lives |
| 32-bit arithmetic | Add and wrap, multiplication split into 16-bit halves, conversion to signed, in the same kind of loop | Whether 32-bit values are kept unsigned or signed |
| 64-bit arithmetic | Add, multiply, shift, on values above and below 2^60. Later: counters in the translated kernel for the share of operations that exceed 2^60 during boot | Large integers or pairs of 32-bit halves; which VM instructions are worth adding |
| Calls | A send to self, `perform:`, a table lookup followed by `perform:`, by number of arguments | The representation of function pointers |
| Method limits | Per kernel function: number of values, temporaries after colouring, expression stack depth, distinct callees, constants, bytecode size; the distribution, and how many functions exceed each limit | How much effort the overflow paths deserve, and which VM limits to raise |
| What the JIT accepts | Run translated methods long enough and read the share of compiled methods from the VM's statistics. Compare a function emitted with and without values left on the stack at labels | The rules for the code the translator emits |
| Process switching | 1,000,000 round trips between two processes through semaphores | The design of task switching |
| Interrupt latency | Record, during boot, the time from setting a flag to the handler running | Whether kernel loops need flag tests too |
| Copying a context chain | A copy in the middle of calls 10, 100 and 1,000 deep; does the copy return correctly, and how long does it take. Taken on a stand-in for the kernel: it returns, at about 4 µs a context ([measurements](../measurements.md#fork-on-a-stand-in-for-the-kernel)) | The design of `vfork` and `fork` |
| Copying user memory | Copy 64 KiB, 1 MiB and 16 MiB inside the kernel's memory from translated code; count the copies during `fork` followed by `execve`. Taken on a stand-in for the kernel, with an exit in place of the `execve`: two copies, 0.46 ms each for 1 MiB ([measurements](../measurements.md#fork-on-a-stand-in-for-the-kernel)). Under the real kernel: not yet | The design of `fork` ([0018](../decisions/0018-fork-without-an-mmu.md)) |
| Large memory and GC | Hold a 256 MiB and a 1 GiB `ByteArray`; time a full garbage collection and saving the image | The upper limit for memory size |
| Translation time and image size | Seconds to read and translate the kernel, number of methods, size of the saved image | How the translator fits into the build |
| Boot time | Seconds from `start_kernel` to the end of the initcalls, next to Linux/Wasm and User Mode Linux | Whether continuing is worthwhile |

## When to step back

- If booting is too slow to repeat checks: first cut the configuration
  (tinyconfig); if that is not enough, ask whether to move the goal one stage
  earlier. No threshold has been set; it will be set when the first boot time
  exists.
- The conditions under which individual decisions are revisited are in each
  [decision record](../decisions/README.md).
