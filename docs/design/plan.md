# Plan

The order in which the system is built, the check that ends each stage, the
way out when a stage fails, and what has to be measured before certain
choices can be made.

The stages and the measurements are a plan, **not verified** by anything but
the first three having been reached. Where the project stands is in the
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
| Kernel | A small init runs | Initramfs, loading an executable, system call entry, an `/init` without libc | `/init` prints and exits, and the kernel logs that | If loading at `execve` fails, assemble the program's methods at build time and keep them in the image |
| Kernel | A busybox shell | musl and busybox, `vfork`, signals, console input | `ls /proc` prints in the shell | If `vfork` cannot be built, fall back to `clone` as Linux/Wasm does |
| Kernel | A block device | A small synchronous driver | An ext4 image mounts and can be read | Move towards virtio |

Which kernel stage is the project's first goal has not been decided; the
recommendation is the shell
([open questions](../decisions/README.md#not-decided-yet)).

The first week was planned as: the two VM stages, the first two translator
stages, and the first five measurements below. No kernel-side code is
written during the first weeks. If `arch/pharo` were
written before the translator and the representation of memory have settled,
the shape of the services it asks of Pharo would have to change afterwards.

What gets implemented in the translator is decided by counting, not by
guessing: once the kernel compiles to bitcode, its instructions, intrinsics
and types are counted and implemented in order of frequency
([decision 0004](../decisions/0004-scope-is-what-linux-needs.md)).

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
| Copying a context chain | `copyStack` in the middle of calls 10, 100 and 1,000 deep; does the copy return correctly, and how long does it take | The design of `vfork` |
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
