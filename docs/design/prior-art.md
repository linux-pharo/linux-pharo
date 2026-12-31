# Prior art

Two families of earlier work matter here: kernels that run hosted and are
architectures of Linux, and tools that run C on a virtual machine that is not
a CPU.

Everything in the tables below was read in the linked sources on 2026-12-31,
at the versions listed in
[measurements](../measurements.md#what-was-read-and-what-was-not). Where only
a README or a description was read, the entry says so. The conclusions drawn
from them are marked as ours.

## What "adding an architecture" means

`arch/<name>/` holds the implementation of what generic kernel code asks of
the machine: boot, task switching, interrupt masking, the clock, the crossing
to user space, memory initialization. A port starts with the minimum of files
and symbols that make the build pass; since boot follows a single path, most
functions can begin empty and be filled in one by one
([LWN: Porting Linux to a new processor architecture, part 1](https://lwn.net/Articles/654783/)).

The machine need not be a processor. The three ports below each put a hosted
environment into `arch/`. It helps to separate two layers:

- the **instruction layer**: what the compiler emits (host machine code,
  WebAssembly, and here Pharo bytecode);
- the **host layer**: what the C in `arch/` calls (host system calls, a
  table of functions supplied by the host, JavaScript functions, and here
  Pharo methods).

## Hosted kernels compared

| | Instructions | Memory | Interrupts | Task switching | User space |
|---|---|---|---|---|---|
| User Mode Linux ([arch/um](https://github.com/torvalds/linux/tree/master/arch/um)) | Host machine code | With MMU: a host process per `mm_struct`, with mappings that follow the page tables. Without MMU: the "physical memory" file is mapped once | Host signals (SIGALRM, SIGIO). While disabled, `signals_enabled` is false and arrivals are recorded in `signals_pending` and replayed later | `switch_threads` jumps with `setjmp` and `longjmp` | Runs in host processes; system calls are caught with ptrace or seccomp |
| LKL ([arch/lkl](https://github.com/lkl/linux/tree/master/arch/lkl)) | Host machine code | One block obtained from the host (`mem_alloc` or `page_alloc`) and given to memblock. No MMU by default | A host thread calls `lkl_trigger_irq`. If `irqs_enabled` is false the interrupt is only marked, and `arch_local_irq_restore` replays it | A host thread and a semaphore per task: raise the next task's semaphore, wait on your own | None. The application calls `lkl_syscall` as a function |
| Linux/Wasm ([arch/wasm](https://github.com/joelseverin/linux/tree/wasm-7.0/arch/wasm)) | wasm32 (wasm64 selectable) | One linear memory shared by all CPUs. No MMU | No interrupts and no preemption. One CPU is dedicated to interrupts and picks them up in its idle wait | Not possible: there is no way to switch call stacks. Each task gets a host thread (a Web Worker), SMP is mandatory, and locks make them run in turn | `.wasm` files are executables (`binfmt_wasm`); musl and busybox are patched |

Where each row was read:

- User Mode Linux: `arch/um/os-Linux/signal.c`,
  `arch/um/os-Linux/skas/process.c`, `arch/um/include/asm/irqflags.h`, and
  [nommu-uml.rst](https://github.com/torvalds/linux/blob/master/Documentation/virt/uml/nommu-uml.rst).
- LKL:
  [host_ops.h](https://github.com/lkl/linux/blob/master/arch/lkl/include/uapi/asm/host_ops.h)
  (the table `lkl_host_operations`),
  [threads.c](https://github.com/lkl/linux/blob/master/arch/lkl/kernel/threads.c),
  [irq.c](https://github.com/lkl/linux/blob/master/arch/lkl/kernel/irq.c),
  `kernel/syscalls.c`, `mm/bootmem.c`, and
  [Kconfig](https://github.com/lkl/linux/blob/master/arch/lkl/Kconfig)
  (`depends on !SMP`, `select NO_PREEMPT`, `select UACCESS_MEMCPY`,
  `select GENERIC_ATOMIC64`; an MMU is an option).
- Linux/Wasm: `arch/wasm/Kconfig` (its first comment says that wasm "must
  run on many CPUs, as a task cannot be preempted", and it has `select SMP`,
  `select ARCH_NO_PREEMPT`, `select UACCESS_MEMCPY`),
  [process.c](https://github.com/joelseverin/linux/blob/wasm-7.0/arch/wasm/kernel/process.c)
  (the comment on `__switch_to`),
  [smp.c](https://github.com/joelseverin/linux/blob/wasm-7.0/arch/wasm/kernel/smp.c)
  (the comment on the interrupt CPU),
  [binfmt_wasm.c](https://github.com/joelseverin/linux/blob/wasm-7.0/fs/binfmt_wasm.c),
  and the README and `runtime/linux.js` of
  [linux-wasm](https://github.com/joelseverin/linux-wasm). Comments and
  configuration were read; the implementation was not read through.

### How Linux/Wasm is built

- Its author wrote to the kernel mailing list in November 2025 that after
  about two years the kernel boots and basic programs run from a shell
  ([LWN's copy](https://lwn.net/Articles/1044787/)).
- The kernel is built with clang and wasm-ld. The wasm-ld comes from an LLVM
  patched to read GNU ld linker scripts, and a thin wrapper translates
  ELF-style command lines
  ([README](https://github.com/joelseverin/linux-wasm)).
- User programs are wasm built with `-fPIC` and `-shared` (same README).
- In its musl patch, `vfork` prints that it is not implemented and to use
  `clone`, `setjmp` does nothing and `longjmp` aborts
  ([patch](https://github.com/joelseverin/linux-wasm/blob/master/patches/musl/0001-NOMERGE-Hacks-to-get-Linux-Wasm-to-compile-minimal-a.patch),
  `src/process/vfork.c` and `src/setjmp/longjmp.c`).
- The project is three repositories: the entry repository (scripts, runtime,
  patches), a kernel fork with one branch per kernel version, and an LLVM
  fork. That layout is the model for
  [ours](../decisions/0008-four-repositories.md).
- A second, independent port exists: [tombl/linux](https://github.com/tombl/linux).
  Only its `arch/wasm/Kconfig` was read; it also selects SMP and
  `ARCH_NO_PREEMPT` and has no MMU.

### An earlier attempt, in the asm.js era

[LKL.js](https://retrage.github.io/2018/07/25/lkl-js-en.html) compiled LKL
to JavaScript with Emscripten, running a kernel without an emulator. Tasks
are Emscripten pthreads, which need SharedArrayBuffer. It added no new
`arch/`; it put LKL's host layer on top of Emscripten.

## What we take from whom

These are our conclusions, not statements from the sources.

- **The host layer follows LKL.** A kernel that boots on nothing but a table
  of host functions (print, clock, timer, semaphores, threads, memory), with
  one CPU, no MMU, and interrupts deferred by a flag, maps directly onto
  Pharo: host threads become Pharo processes, host semaphores become Pharo
  semaphores.
- **Building the kernel follows Linux/Wasm.** It is the example of kernel C
  compiled to something that is not machine code and brought up to a shell:
  the clang configuration, headers without inline assembly, user space
  without an MMU, an executable loader.
- **The instruction layer follows Sulong** (below): LLVM bitcode run on
  another VM without becoming machine code.
- **User Mode Linux** is a reference only for its no-MMU mode and for
  deferring signals with a flag. It leans on host machine code and host
  processes everywhere else.

The difficulties of Linux/Wasm (no stack switching, no interruption, no
`vfork` or `setjmp`) come from the limits of WebAssembly as a machine. The
Pharo VM has process switching, preemption by priority and copyable
contexts, so `arch/pharo` should be able to have a plain `switch_to` on one
CPU. That expectation is the central bet of the design and has not been
tested ([machine.md](machine.md#scheduling-and-interrupts)).

## How others split their repositories

Looked up on GitHub on 2026-12-31 (repository metadata and directory
listings). What we take from each is our conclusion.

| Project | Split | What we take |
|---|---|---|
| Linux/Wasm | Three: [linux-wasm](https://github.com/joelseverin/linux-wasm) (new: build script, runtime, patches for musl and busybox), [linux](https://github.com/joelseverin/linux) (fork; one branch per kernel version such as `wasm-6.19.3`, which is 8 commits on top of the tag v6.19.3), [llvm](https://github.com/joelseverin/llvm) (fork; changes to wasm-ld and the assembler). Versions are pinned by branch names inside the script | An entry repository next to the forks, a branch per kernel version, shallow fetching |
| LKL | One: [lkl/linux](https://github.com/lkl/linux), a kernel fork that contains `arch/lkl` and `tools/lkl` (the host side and tests) | A change across the boundary is one commit. The tool is buried in the kernel tree, so this is only our fallback |
| llvm-mos | [llvm-mos](https://github.com/llvm-mos/llvm-mos) (LLVM with a new target, about 3.3 GB) and [llvm-mos-sdk](https://github.com/llvm-mos/llvm-mos-sdk) (runtime, about 21 MB) | The shape after a backend exists: a fork of LLVM in front, loader and runtime behind |
| Cheerp | [cheerp-compiler](https://github.com/leaningtech/cheerp-compiler) is active; the earlier separate `cheerp-llvm` and `cheerp-clang` repositories are archived | Do not split too finely (that they were merged for this reason is our reading) |
| Sulong, llvm-cbe, wasi-sdk | Sulong is a directory inside [oracle/graal](https://github.com/oracle/graal). [llvm-cbe](https://github.com/JuliaHubOSS/llvm-cbe) is a small repository built against an installed LLVM. [wasi-sdk](https://github.com/WebAssembly/wasi-sdk) points at llvm-project with a submodule | A tool that uses LLVM can be a small repository of its own, without a copy of LLVM |

## C on another VM

- [Sulong](https://github.com/oracle/graal/blob/master/sulong/README.md)
  runs LLVM bitcode on GraalVM: C, C++, Fortran and other languages that
  compile to bitcode. (Its README was read; its papers were not.)
- [llvm-cbe](https://github.com/JuliaHubOSS/llvm-cbe) turns LLVM IR into C.
  (Only the repository description was read.)
- [NestedVM](http://nestedvm.ibex.org/) compiles with GCC to MIPS binaries
  and translates those to Java class files, running unmodified C on the JVM.
- [asmble](https://github.com/cretz/asmble) compiles WebAssembly to the JVM.
  (Only the repository description was read.)
- [wasm2c](https://github.com/WebAssembly/wabt/blob/main/wasm2c/README.md)
  translates WebAssembly to C: an example of using wasm as an intermediate
  form to stop at. (Only that it exists and its headings.)
- [binaryen's I64ToI32Lowering](https://github.com/WebAssembly/binaryen/blob/main/src/passes/I64ToI32Lowering.cpp)
  splits 64-bit integers into pairs of 32-bit ones. Its opening comment says
  it is an internal pass for wasm2js that does not preserve all of wasm's
  semantics.
- **Lowcode** added instructions for C types (integers, pointers) to the
  Pharo VM ([HAL record](https://hal.science/hal-01353884); only title and
  abstract were seen, through a search result). The implementation,
  [ronsaldo/pharo-vm-lowcode](https://github.com/ronsaldo/pharo-vm-lowcode),
  is archived and was last updated in 2016. The Sista V1 specification still
  reserves an inlined-primitive set for it
  ([machine.md](machine.md#instructions)). It is the closest precedent for
  [changing the VM](vm-changes.md), and should be read properly before the
  instruction set is fixed.
- Pharo projects that use LLVM exist, for example
  [QDucasse/LLVMBindings](https://github.com/QDucasse/LLVMBindings) and
  [pharo-llvmDisassembler](https://github.com/pharo-project/pharo-llvmDisassembler).
  (Not read.) A tool that reads LLVM IR or WebAssembly and produces Pharo
  methods did not turn up in GitHub repository searches for "pharo llvm",
  "pharo wasm" and "pharo webassembly". Code search was not available, so
  this is a statement about those searches only.
