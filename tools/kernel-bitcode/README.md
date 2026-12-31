# tools/kernel-bitcode

Compiles a whole kernel to LLVM bitcode, one file per object, for the stage
"count the whole kernel" of the [plan](../../docs/design/plan.md): put every
function through the translator without running it, and count instructions,
intrinsics, types and the functions that exceed a method's limits.

```sh
tools/kernel-bitcode/kernel-bitcode.sh WORKDIR          # prints what it would do
tools/kernel-bitcode/kernel-bitcode.sh --run WORKDIR    # does it
```

The launcher next to the script runs it on rented CPUs
([Modal](https://modal.com)) and brings the output back. Without `--run` it
only says what the run would cost at most. It reads its keys from the
environment.

**First run, 2026-12-31**: 498 bitcode files (9.5 MB) from 16 CPUs in 1 minute
46 seconds, including the preparation of the machine. One source did not
compile (`usr/initramfs_data.S`, assembler). An unpatched clang 21 is enough.
The census of those files with llvm2pharo: 9,756 functions, 515,572
instructions, read and translated in 1 minute 35 seconds on two busy CPUs.

## Which tree, which configuration

- **Tree**: Linux/Wasm, `joelseverin/linux` branch `wasm-7.0` at a fixed
  commit. Mainline has no architecture that compiles for a wasm32 triple,
  and `arch/pharo` does not exist yet. Using this tree for counting is the
  working plan of the design ("base kernel", in the decisions' open list).
- **Configuration**: `wasm32_nommu_defconfig`, the port's own: no MMU, built
  up from `tinyconfig`. It is close to what `arch/pharo` will select. Linux/Wasm
  builds for many CPUs where `arch/pharo` will have one, so SMP code is
  counted that will not be needed; the counts are an upper bound.
- **Compiler**: an unpatched clang 21 through the wrappers of
  `joelseverin/linux-wasm` (`tools/fake-llvm`), which turn the kernel's
  options into ones clang accepts for WebAssembly. Linux/Wasm's patches to
  LLVM are in the assembler and the linker; this recipe stops before linking
  and switches `EXPORT_SYMBOL` off, so they are not needed: the first run
  confirmed it.
- **Not everything may be bitcode.** The kernel reads constants back out of
  assembler text it makes with `-S` (`bounds.s`, `asm-offsets.s`), and a host
  tool inspects the object of `scripts/mod/empty.c`. So `-emit-llvm` is added
  by a wrapper around clang for ordinary compilations only, not through
  `KCFLAGS`. The goal of the build is `.`, the kernel's name for "every
  directory": it makes every `built-in.a` and links nothing.

## What comes out

Under `WORKDIR/out`: the bitcode files in the tree's layout, their list, the
objects that are not bitcode (assembler sources), the build log, the sources
that failed, and one archive of all that. Then, with llvm2pharo:

```sh
cd WORKDIR/out
/path/to/llvm2pharo/scripts/census.sh $(cat bitcode-files.txt) > census.txt
```

## What it needs

On Linux x86_64 or arm64: git, make, gcc (host tools of the kernel), flex,
bison, bc, python3 (the wrappers), zstd, clang 21 with lld and the LLVM tools.
The census needs what llvm2pharo needs (a Pharo VM and image, libLLVM).

Measured on the first run, and the estimates made before it:

| | Measured | Estimated before |
|---|---|---|
| Bitcode | 498 files, 9.5 MB | "a few thousand files", under 1 GB |
| Compiling, 16 CPUs | 1 min 46 s with the machine's preparation | under 10 minutes |
| Compiling, 2 CPUs | not run | 30 to 60 minutes |
| Census, 2 busy CPUs | 1 min 35 s | 5 to 15 minutes on one CPU |

The configuration is smaller than was guessed: a no-MMU kernel built up from
tinyconfig is about 500 files, not thousands. Two CPUs would do it in a few
minutes; the rented machine is for repeating it with other configurations.

## What the first census says

From `scripts/census.sh` of llvm2pharo over the 498 files, each file on its own
(so every global defined in another file counts as external; linking comes
with the layout stage):

- The ten most frequent instructions are `br`, `load`, `getelementptr`,
  `icmp`, `call`, `store`, `phi`, `add`, `and`, `ret`: all translated.
- Not translated yet, by frequency: `fence` (3,698), `atomicrmw` (2,044),
  inline assembly that reads the current task (1,606; this is Linux/Wasm's
  `current`, and `arch/pharo` will have its own), `cmpxchg` (386),
  `llvm.memmove` (217), indirect calls with more than four arguments (122),
  `llvm.ctlz` (38), constant expressions `add` and `sub` (45),
  `llvm.prefetch` (30), `llvm.uadd.sat` (27), and about twenty kinds that
  occur fewer than ten times (128-bit integers, `cttz`, `ctpop`, `scmp`,
  WebAssembly's own intrinsics).
- Three functions of 9,756 do not fit a method frame (`blake2s_compress_generic`,
  `chacha_permute`, `show_stat`).

With one CPU, `fence`, `atomicrmw` and `cmpxchg` are plain reads and writes,
so the first three entries are small. The full list is the next work order.

## The whole kernel as one module

`llvm-link` joins the 498 files into one module in two seconds. After that the
only globals the kernel leaves undefined are 48 symbols that its linker script
provides: the borders of sections (`__initcall_start`, `__setup_start`,
`__start___param`, `__bss_start`, ...). `linux-wasm.sections` gives llvm2pharo
the order of the sections and those symbols, in its own small format.

```sh
cd WORKDIR/out
llvm-link $(cat bitcode-files.txt) -o linked.bc
/path/to/llvm2pharo/scripts/report.sh linked.bc /path/to/tools/kernel-bitcode/linux-wasm.sections
```

Second count, 2027-01-01, on two busy CPUs:

| | |
|---|---|
| Functions defined | 9,751 |
| Translated to methods | 9,748 |
| Refused (a method that fails when called) | 3: `__multi3` and `mul_u64_add_u64_div_u64` (128-bit integers), `proc_map_files_instantiate` (`llvm.bitreverse`) |
| Functions declared and left to the host | 117 |
| Host hooks (assembler text, WebAssembly intrinsics) | 6 |
| Globals | 9,504, all placed |
| Methods with more than 60 literals (the JIT limit of a released VM) | 316 |
| Methods with more than 255 literals (the limit on the project's VM branch) | 1 |
| Methods that need the large frame | 2,077 |
| Largest method | 27,503 bytes of bytecode |
| All methods | 4.8 MB in memory |
| Linear memory with the globals | 2 MiB |
| Reading the bitcode | 21 s |
| Translating | 236 s |

No function exceeds the frame any more.

Third count, the same day, on a quiet machine (4 CPUs, arm64) with llvm2pharo
at "Return addresses and label addresses read as zero": all 9,751 functions
become methods, in 6 s of reading and 31 s of translating. The stage "count
the whole kernel" asks that every function becomes a method: it is reached
for this kernel. 316 methods still have more than 60 literals, one more
than 255.
