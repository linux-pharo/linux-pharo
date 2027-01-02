# Plan

The order in which the system is built, the check that ends each stage, the
way out when a stage fails, and what has to be measured before certain
choices can be made.

Stages marked "Reached" have passed their check. Everything else is a plan
and **not verified**. Where the project stands is in the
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
| Translator | Translate part of `lib/` | Self-contained kernel code: strings, sorting, CRC, `vsnprintf` | Same inputs, same results as the reference. An unknown instruction stops the tool with its name. **Reached**: 19 files, 18 driver functions with 1,000 inputs each ([checks/kernel-lib](../../checks/kernel-lib)); one function with 128-bit integers is left out | Let large integers handle 64-bit values and get it right first; look at speed afterwards |
| Translator | Count the whole kernel | Compile the kernel to bitcode and put all of it through the tool, without running it. Count functions, instruction kinds, intrinsics, module-level assembly, sections | Every function becomes a method. **Reached**: all 9,751 functions of the linked Linux/Wasm kernel become methods, and all 7,480 of the mainline kernel with `arch/pharo` that `versions.lock` names; none exceeds the frame; 316 methods of the former exceed 60 literals and one exceeds 255 ([tools/kernel-bitcode](../../tools/kernel-bitcode)). The functions that exceed a limit (63 temporaries, frame of 56, 15 arguments, 60 literals) are listed by number and name | Handle them as in [translation.md](translation.md#staying-inside-the-method-limits). If the kernel cannot be compiled to bitcode, borrow the tree and build of Linux/Wasm |
| Translator | Lay out vmlinux | Place globals by section in linear memory; create the boundary symbols; fill in initial values that are addresses | The tables can be walked inside the image. **Reached**: the kernel finds its initcalls and its parameters in the tables that the translator places | Layout by wasm-ld, then translation from wasm ([translation.md](translation.md#layout-the-translator-as-linker)) |
| Kernel | First `printk` | The skeleton of `arch/pharo` (configuration, entry, `setup_arch`, console); call `start_kernel` | A line starting with "Linux version" appears on Pharo's standard output. **Reached**, and checked on every change by `build.sh` and the [boot workflow](../../.github/workflows/boot.yml) | Look at where it stopped in the Pharo debugger |
| Kernel | To the end of the initcalls | Memory, interrupt flags, clock, task switching, idle | The boot log reaches the search for an init (and the panic that says none was found). **Reached** | Too slow: cut the configuration down to tinyconfig. Interrupts do not arrive: use the first of the designs in [kernel-port.md](kernel-port.md#delivering-interrupts) |
| Kernel | A small init runs | Initramfs, loading an executable, system call entry, an `/init` without libc | `/init` prints and exits, and the kernel logs that. **Reached** ([user-space.md](user-space.md)) | If loading at `execve` fails, assemble the program's methods at build time and keep them in the image |
| Kernel | A busybox shell | musl and busybox, `vfork`, signals, console input | `ls /proc` prints in the shell. **Reached** with busybox 1.38.0, unchanged, and its `hush` shell, from a script and from lines typed at the prompt; checked on every change by `build.sh` ([user-space.md](user-space.md)) | If `vfork` cannot be built, fall back to `clone` as Linux/Wasm does |
| Kernel | A block device | A small synchronous driver | An ext4 image mounts and can be read. With the RAM disk of Linux as the device it does, and can be written ([kernel-features.md](kernel-features.md)); a disk that outlives the kernel is there too, a file of the host ([computer.md](computer.md#the-disk)) | Move towards virtio |

What gets implemented in the translator is decided by counting, not by
guessing: the instructions, intrinsics and types in the kernel's bitcode are
counted, and the most frequent come first
([decision 0004](../decisions/0004-scope-is-what-linux-needs.md)).

## After the shell

What this project produces is a Linux: `arch/pharo`, the translator and the
changes to the VM. The stages after the shell are of four kinds. The **main
road** makes that Linux carry more of an ordinary user space. The
**demonstrations** run existing emulators on it, to show how much it carries;
they are yardsticks, and no development is done for their sake alone. The
third kind runs **many small Linux machines** in one Pharo and lets the tools
for containers drive them. The fourth makes **one Pharo** use all of a large
machine. What is not marked "Reached" is a plan, **not verified**. The reasons
and the candidates for the demonstrations are in
[guest-systems.md](guest-systems.md).

### The main road

| Stage | Finished when | Needs | Biggest worry | If it fails |
|---|---|---|---|---|
| A busybox shell | `ls /proc` prints in the shell (the row above). **Reached** | musl; `vfork`; signals; console input; busybox configured for a kernel without an MMU (its `hush` shell) | None left | |
| `fork` | A program forks, the child changes a variable and exits, and the parent still reads the old value; then busybox `ash`, which needs `fork`, prints the output of `(cd /; pwd) \| cat`. **Reached**, on arm64 and x86-64, by giving every process a memory of its own ([decision 0025](../decisions/0025-a-memory-of-its-own-for-every-process.md)): [`fork.c`](../../tools/user/fork.c) and [`forks.sh`](../../tools/user/forks.sh) run in every boot | The copy of a chain of contexts | A `fork` copies the whole memory of the process: about half a millisecond for each MiB | |
| A small musl distribution | A root file system in the shape of Alpine (musl, busybox with `ash`, an init with shell scripts, a few packages), built for this machine from unchanged sources, boots from the block device to a login prompt through its own init scripts | A block device that outlives the kernel; a way to build packages to bitcode. Already there: `fork`, and one class per program shared by its processes ([0021](../decisions/0021-programs-as-method-files.md)) | Build systems of packages expect a linker and ELF files, and here there is neither ([user-space.md](user-space.md#compiling-a-program)). How many packages build without patches is not known | A fixed set of programs built by hand in the initramfs, without a package manager |
| Out to the network | A program in this Linux fetches a page over HTTP from outside, and `curl` on the host reaches a server inside, without root. **Reached** with [`gateway.sh`](../../tools/network/gateway.sh) ([network.md](network.md#out-to-the-internet-and-in)) | The switch and the network device, which are there; address translation written in Pharo (`VGGateway` of mininet-pharo) | None left | |
| Threads and floating point | A program with two threads, and `awk` with fractions, give the same output as outside. **Reached**: `awk` and mruby for floating point ([translation.md](translation.md#floating-point)), [`threads.c`](../../tools/user/threads.c) and pigz ([checks/threads](../../checks/threads/README.md)) for threads ([user-space.md](user-space.md#threads)) | The kernel's futex; a stack, a thread pointer and thread-local variables for each thread | None left | |
| A current kernel, compiled inside by gcc | The kernel that gcc built in this Linux boots | `fork` and room for 64 MB of machine code, which are there; functions with more values than a method can hold | The size of `cc1`, the compiler proper: about 49,000 functions | A smaller configuration |

### Demonstrations

Each runs an emulator, written by others, as an ordinary process of this
Linux. A demonstration is reached when the line below appears; it is
allowed to be slow.

| Demonstration | Finished when | Needs | Biggest worry | If it fails |
|---|---|---|---|---|
| FreeDOS | Under [8086tiny](https://github.com/adriancable/8086tiny), started from the busybox shell, FreeDOS shows `A:\>` and `dir` lists the floppy | The busybox shell, which is there, and a terminal in raw mode. No `fork`. 8086tiny is one C file of 760 lines and is built without graphics | Keyboard input: the emulator polls standard input and expects a read to return at once when no key was pressed (its start script sets the terminal to `raw min 0`) | Feed the keys from a file; or run 8086tiny on the bare machine without Linux, which shows the translator and not the kernel |
| Ubuntu, Arch, Fedora | In a `chroot` of the distribution's unchanged x86-64 root file system, under a user-space emulator of x86-64, `bash` prints the first line of `/etc/os-release` through a pipe. One check per distribution | `fork`, which is there; a block device that outlives the kernel; an emulator that is an interpreter and builds for a 32-bit machine without an MMU ([blink](https://github.com/jart/blink) is the candidate); 64-bit arithmetic that does not fall off a [cliff](performance.md#the-cliffs) | What the emulator asks of its host that this kernel does not have (`mmap` at a fixed address, `mprotect`), and speed | A statically linked x86-64 program under the emulator first; then the x86-64 Alpine root, which is smaller |
| FreeBSD | FreeBSD, another kernel and not a Linux distribution, prints `login:` on the serial console of an emulator of a whole machine | An emulator of a whole machine that is an interpreter written in C; a disk image on the block device; a kernel memory several times the guest's | Time: a boot is billions of guest instructions, each of them many translated operations. And no candidate has been tried or even chosen | Stop at the guest kernel's first boot messages, and say so |

The shell and `fork` are reached. The order from here is: FreeDOS (it needs
nothing more), the small distribution, the three distributions, FreeBSD. The
way out to the network, threads, and the kernel built by gcc do not wait for
these.

### Many small machines, driven by Docker

The aim: one Pharo image runs many small Linux machines, one for each
container, and the `docker` command starts and lists them.

Two machines, and three, already boot in one image and reach each other
through a switch ([network.md](network.md)). Machines of one kernel share
its class and methods; each has a memory of its own. They all run on one
processor.

| Stage | Finished when | Needs | Biggest worry | If it fails |
|---|---|---|---|---|
| Many machines in one image | 100 machines of one kernel, each booted from `start_kernel`, are at their shell prompts, and each answers a command on its own console. Stopping one leaves the others answering. The numbers below are measured and published. **Reached**: the `docker` workflow runs `many.sh 100` ([measured](hypervisor.md#what-was-measured)) | One interface in Pharo that starts, stops and lists machines. The switch, which is there, if the machines are to reach each other | The memory that each machine adds. How long it takes until the last one is ready | Fewer machines; a smaller kernel configuration and less memory for each |
| The platform `linux/pharo` | One tag holds an image for `linux/arm64` and one for `linux/pharo`, and a machine in Pharo, booted with the files of the second as its root, prints what a container of the first prints for the same command | The programs of the image built beforehand as method files ([0021](../decisions/0021-programs-as-method-files.md)); a way to turn the layers of an image into the root file system of a machine | Images hold machine code, so each program has to be built again from its source | A few images built by this project, their files handed to the machine without a registry |
| The `docker` command | With `DOCKER_HOST` set to a web server in the image, `docker run -d` 100 times gives 100 machines that `docker ps` lists, `docker logs` prints what one of them wrote, and `docker rm -f` gets rid of it | The two stages above; an HTTP server in the image that answers the Docker Engine API | How much more of the API the clients expect. Whoever reaches the server controls the machines, so it listens on a Unix socket or the loopback address only | A shim for containerd in place of the Engine API |

The order is the order of the table.

#### How each stage is checked

`tools/machines/many.sh` is written
([hypervisor.md](hypervisor.md)); the other scripts named here are not.

Many machines:

```sh
tools/machines/many.sh 1
tools/machines/many.sh 10
tools/machines/many.sh 100
```

Each run reports how many of the machines are at their prompts, the resident
memory of Pharo, the seconds from the start to the last prompt, and
the CPU time of the VM during ten seconds in which nothing is typed. The
difference in memory between the runs, divided by the difference in machines,
is what one more machine costs.

The platform:

```sh
docker buildx build --platform linux/arm64,linux/pharo -t $IMAGE --push .
docker buildx imagetools inspect $IMAGE             # lists both platforms
docker run --rm --platform linux/arm64 $IMAGE cat /etc/motd
tools/machines/run-image.sh $IMAGE cat /etc/motd    # prints the same text
```

The `docker` command:

```sh
export DOCKER_HOST=tcp://127.0.0.1:2375
for i in $(seq 100); do
  docker run -d --name guest$i --platform linux/pharo $IMAGE sh -c 'echo hello; sleep 600'
done
docker ps -q | wc -l      # 100
docker logs guest1        # hello
docker rm -f guest1
docker ps -q | wc -l      # 99
```

#### What is known already

Tried on one computer with Docker 29.10.2, buildx 0.39.1 and the containerd
image store, without a registry:

- `docker buildx build --platform linux/arm64,linux/pharo` accepts the name
  `linux/pharo` and puts both images under one tag.
- `docker run --platform linux/pharo` picks that image, and the ordinary
  runtime then stops with `exec format error`. The Docker daemon cannot run
  these images; the server in the image has to take its place.

The `docker` command (29.10.2) was pointed at a stand-in server that only
gives fixed answers. Besides `/_ping`, it made these calls:

| Command | Calls |
|---|---|
| `docker run -d` | `POST /containers/create`, `POST /containers/{id}/wait`, `POST /containers/{id}/start` |
| `docker ps` | `GET /containers/json` |
| `docker logs` | `GET /containers/{name}/json`, `GET /containers/{id}/logs` |
| `docker rm -f` | `DELETE /containers/{name}` |

`docker run` without `-d` also needs `POST /containers/{id}/attach`, which
turns the connection into a raw stream. Pulling an image and `docker compose`
need more calls, which were not all looked at.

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

**Where it stands.** Two threads of one VM take turns: only one of them runs
at a time. They do **not** run at the same time yet. This VM is not published
yet. The VM in `versions.lock` has one thread for Smalltalk.

| Stage | Finished when | Needs | Biggest worry | If it fails |
|---|---|---|---|---|
| Two threads take turns | The tests of the Pharo image pass with two threads, and one thread alone is not clearly slower than before | The VM's state split into what belongs to the whole VM and what belongs to one thread. Today it is global variables of the C code | A piece of state that was missed: the signal handlers, the timer and the JIT's code zone all assume one thread | Find the piece with the tests; the released VM stays in use |
| Two threads at the same time, without the JIT | Two threads do clearly more work in the same time than one. The factor is measured and published | Room for new objects for each thread; a garbage collection that stops all threads first | The heap: two threads that fight over it gain nothing | An object memory for each processor (below) |
| The same with the JIT | The same check with compiled methods | A safe way to change machine code that another thread may be running | How often all threads have to stop | The JIT on one thread only |
| Two processors for Linux | One Pharo process boots this Linux with `nproc` printing 2, and two busy programs finish in clearly less than twice the time of one | The stages above; instructions that are atomic across threads; `SMP` in `arch/pharo` | The image's side of the kernel, which assumes that one task runs at a time | Linux stays with one processor, as today |
| More than 4 GiB | A program in this Linux fills and checks 8 GiB | Pointers of 64 bits in the translator and the kernel. An address stays far below 2^60, so it is still a SmallInteger | How much slower the code becomes when every pointer is a 64-bit value ([the cliffs](performance.md#the-cliffs)) | Stay with 4 GiB for the kernel and for each process |
| Kubernetes, pods first | `kubectl get nodes` lists this Linux as ready and `kubectl logs` prints what a busybox pod wrote. The control plane runs on an ordinary Linux | `fork` and a network device, which are there; a way from the switch in the image to the network outside; a small agent beside Pharo that speaks to the cluster for it ([Virtual Kubelet](https://github.com/virtual-kubelet/virtual-kubelet) is the candidate). Images of containers hold machine code, so a pod runs only programs translated beforehand | Keeping pods apart. A program cannot reach the memory of another one, but control groups and namespaces were not tried for this | One pod at a time |
| Kubernetes, all of it | A Kubernetes API server that runs in the same Pharo answers `kubectl get nodes` | The stages above; threads; control groups and namespaces; programs in Go as methods. Go does not go through LLVM; its compiler has a [WebAssembly output](https://go.dev/wiki/WebAssembly), without threads | Go: its runtime expects threads and a large address space, and its machine code cannot run here | Stop at the stage before, which needs no program in Go inside Pharo |

One heap means that every Smalltalk program can use the threads, as with
[RoarVM](https://stefan-marr.de/2010/11/roarvm-the-manycore-squeakvm/). It also
means changes to the garbage collector and the JIT.

The VM's collector for young objects is David Ungar's
[Generation Scavenging](https://people.cs.umass.edu/%7Eemery/classes/cmpsci691s-fall2004/papers/p157-ungar.pdf)
(1984), which was first built for Berkeley Smalltalk. The work that became
OCaml 5 [compared two collectors](https://arxiv.org/abs/2004.11663) for young
objects: one that runs beside the program but breaks the C interface, and one
that stops all threads and keeps it. OCaml 5 uses the second.

The way back is an object memory for each processor, where only the linear
memory of the Linux is shared. Ordinary objects then do not cross from one
processor to another. That is enough for the Linux: its processors share
bytes, and a translated method computes with SmallIntegers. It would not help
other Smalltalk programs.

## What to measure

Numbers that choices depend on.

| Measurement | How | Decides | Taken? |
|---|---|---|---|
| Memory access | Loops with reads and writes of each width, minus the empty loop | How a load and a store are compiled | Yes: a 32-bit load takes 3.8 ns on arm64 and 2.2 ns on x86_64 ([decision 0019](../decisions/0019-the-vm-knows-the-linear-memory.md)) |
| 32-bit arithmetic | Add and wrap, multiplication split into 16-bit halves, in the same kind of loop | What the translator emits | Yes ([measurements](../measurements.md#single-operations)) |
| 64-bit arithmetic | Add, multiply, shift, on values above and below 2^60; the share of operations that exceed 2^60 while the kernel runs | Large integers or pairs of 32-bit halves; which VM instructions are worth adding | The single operations, yes. The share in the kernel, no |
| Calls | A send to self, `perform:` | The representation of function pointers | Yes: 1.3 and 3.5 ns ([performance.md](performance.md#what-one-operation-costs)) |
| Method limits | For each function of the kernel: temporaries, stack depth, literals, bytecode size | How much effort the overflow paths deserve, and which VM limits to raise | Yes ([tools/kernel-bitcode](../../tools/kernel-bitcode)) |
| Process switching | Two processes that wake each other through semaphores | The design of task switching | Yes: 123 ns for one switch ([measurements](../measurements.md#the-machine-under-the-small-kernel)) |
| Interrupt latency | The time from raising an interrupt to its handler | Whether kernel loops need flag tests too | With the small kernel, yes: 1 µs, and up to 2 ms more for the timer ([measurements](../measurements.md#the-machine-under-the-small-kernel)). During a boot of Linux, no |
| Copying a context chain | A copy in the middle of calls 10, 100 and 1,000 deep | The design of `vfork` and `fork` | Yes: about 4 µs a context ([measurements](../measurements.md#fork-on-a-stand-in-for-the-kernel)) |
| Copying user memory | Children by `fork`, from processes of several sizes | The design of `fork` ([0025](../decisions/0025-a-memory-of-its-own-for-every-process.md)) | Yes: 0.46 ms for each MiB on arm64 ([measurements](../measurements.md#under-the-real-kernel)) |
| Large memory and GC | Hold a 256 MiB and a 1 GiB `ByteArray`; time a full garbage collection | The upper limit for memory size | In part: 1 GiB of linear memory slows nothing down that was measured. A full collection, no |
| Translation time and image size | Seconds to read and translate the kernel, size of the run image | How the translator fits into the build | Yes ([images.md](images.md#measured)) |
| Boot time | Seconds from `start_kernel` to the search for an init | Whether the kernel can be worked on | Yes: 0.09 s ([images.md](images.md#the-boot-in-both-images)). Next to Linux/Wasm and User Mode Linux, no |

## When to step back

- If booting becomes too slow to repeat checks: first cut the configuration
  (tinyconfig); if that is not enough, ask whether to move the goal one stage
  earlier. Today it is not too slow: GitHub's runners build everything and
  boot it twice in about four minutes.
- The conditions under which individual decisions are revisited are in each
  [decision record](../decisions/README.md).
