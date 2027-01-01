# Overview

## The idea

A Linux architecture, `arch/<name>/`, is where the kernel keeps what the
generic code asks of the machine: starting up, switching tasks, masking
interrupts, the clock, crossing between kernel and user space, setting up
memory. The machine does not have to be a CPU. User Mode Linux, LKL and the
WebAssembly port each put a hosted environment there
([prior-art.md](prior-art.md)).

linux-pharo puts the Pharo VM there. Two layers have to be designed:

- **The instruction layer:** what the compiler's output becomes. Here: Pharo
  methods in Sista V1 bytecode, one per C function.
- **The host layer:** what the C code in `arch/pharo` calls for services.
  Here: Pharo methods, reached by ordinary message sends.

Because both layers end in the same place, the kernel and its host are one
program in one image. There is no emulated CPU, no instruction decoder and no
trap between them.

## From C to a running image

```
kernel C sources
   |  clang --target=wasm32-unknown-unknown -emit-llvm      (unmodified clang)
   v
LLVM bitcode, one module per file
   |  llvm-link
   v
one bitcode module
   |  llvm2pharo, running in a full Pharo image:
   |    read through libLLVM's C API (FFI)
   |    analyze each function (live ranges, stack depth, callees)
   |    assemble one Sista V1 method per function
   |    lay out globals in linear memory, fill in addresses
   v
method file                                                  (decision 0016)
   |  loader, running in a minimal Pharo image together with
   |  the Pharo side of the kernel
   v
vmlinux.image   -- saved image; tools/boot/run.sh boots it
```

Every stage exists. The kernel is developed and checked in the image that
translated it (`tools/boot/boot.sh`); the saved image is made from the same
kernel afterwards and prints the same console
([images.md](images.md#the-boot-in-both-images)).

The triple is borrowed: there is no Pharo target in LLVM, so clang is asked
for wasm32, which gives 32-bit pointers and `long` and accepts no inline
machine code ([decision 0005](../decisions/0005-borrow-the-wasm32-triple.md)).
WebAssembly itself is not on this path. The same C is also compiled to a real
wasm binary and run by node, but only as the reference that translated
methods are checked against
([decision 0001](../decisions/0001-read-llvm-ir-not-wasm.md)).

## What C needs, and what stands in for it

| What a C program expects of a machine | What it is on the Pharo VM | Page |
|---|---|---|
| Memory addressed by numbers | One `ByteArray` for the kernel and one for each process; address 0 is its first byte | [machine.md](machine.md#memory) |
| 32-bit and 64-bit integer arithmetic | SmallIntegers, wrapped explicitly; large integers beyond 60 bits | [machine.md](machine.md#integers), [vm-changes.md](vm-changes.md) |
| Functions and calls | Methods of one class; a call is a send to self | [translation.md](translation.md#lowering-to-sista-v1) |
| Function pointers | An index into a table of selectors, called with `perform:` | [translation.md](translation.md#lowering-to-sista-v1) |
| `goto`, loops, `switch` | Bytecode jumps; a compare tree for `switch` | [machine.md](machine.md#instructions) |
| A call stack per task | The context chain of a Pharo `Process` | [machine.md](machine.md#contexts-and-processes) |
| Stack slots whose address is taken | A second stack inside linear memory | [translation.md](translation.md#llvm-ir-instructions) |
| Task switching | Signal the next task's semaphore, wait on your own | [kernel-port.md](kernel-port.md#tasks-and-switching) |
| Interrupts | A high-priority `Process` that sets a flag; a call put on top of a program that makes no system call | [kernel-port.md](kernel-port.md#delivering-interrupts) |
| Clock and timer | The VM's microsecond clock and `Delay` | [kernel-port.md](kernel-port.md#clock) |
| Console | `Stdio` | [kernel-port.md](kernel-port.md#the-initramfs-and-the-console) |
| Network | A switch written in Pharo | [network.md](network.md) |
| `setjmp` | The image remembers a context and puts it back | [user-space.md](user-space.md#the-c-library) |
| `vfork`, `fork` | A copy of the context chain; for `fork` also of the process's memory | [user-space.md](user-space.md#vfork-clone-and-execve) |
| A linker | The translator: it places sections and creates their boundary symbols | [translation.md](translation.md#layout-the-translator-as-linker) |
| An executable format | The method file | [images.md](images.md) |

The kernel configuration that makes this possible is small: one CPU, no MMU,
no preemption, no modules, 32-bit
([kernel-port.md](kernel-port.md#configuration)).

## The parts and where they live

| Part | Repository | Language |
|---|---|---|
| Translator (reader, analysis, method assembly, layout), method file writer and loader, C runtime | `llvm2pharo` | Pharo |
| Higher limits and repairs of the JIT | `pharo-vm`, branch `linux-pharo` | Pharo (Slang), generated C |
| `arch/pharo`, console and network drivers, executable loader hook | `linux` | C |
| The C library's port | `musl-pharo` | C |
| Pharo side of the kernel (memory, tasks, interrupts, clock, console), the recipe for the run image, the build script, version lock | `linux-pharo` | Pharo, shell |
| The switch between machines, and the cable to QEMU | `mininet-pharo`, `gns3-pharo` | Pharo |

Why they are split this way:
[decision 0008](../decisions/0008-four-repositories.md).

## What is different from the WebAssembly port

The closest existing work is Linux/Wasm, which boots to a shell. Several of
its hard problems come from WebAssembly as a machine: a wasm program cannot
switch its call stack, cannot be interrupted, and has no `setjmp` or `vfork`.
That port therefore runs every task on its own host thread, requires SMP, and
patches the C library around `vfork`
([prior-art.md](prior-art.md#hosted-kernels-compared)).

The Pharo VM has processes with their own context chains, priorities that
preempt, and contexts that are objects and can be copied. So `arch/pharo` is
a plain port with one CPU, an ordinary `switch_to`, timer interrupts, and a
real `vfork` and `fork`. All of this runs in every boot. What Pharo costs in
exchange is speed: every memory access is a bounds-checked primitive, and
integers wider than 61 bits are heap objects. That is why the VM is changed
too ([decision 0006](../decisions/0006-change-the-vm-too.md)).

## What this is not

- Not a CPU emulator written in Pharo that boots a kernel built for some real
  architecture.
- Not about running Pharo on Linux in the usual way.
- Not a general "run any LLVM language on Pharo" tool. The translator covers
  what the kernel needs and stops, by name, at anything else
  ([decision 0004](../decisions/0004-scope-is-what-linux-needs.md)).
