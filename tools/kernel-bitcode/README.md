# tools/kernel-bitcode

Compiles a whole kernel to LLVM bitcode, one file per object, for the stage
"count the whole kernel" of the [plan](../../docs/design/plan.md): put every
function through the translator without running it, and count instructions,
intrinsics, types and the functions that exceed a method's limits.

```sh
tools/kernel-bitcode/kernel-bitcode.sh WORKDIR          # prints what it would do
tools/kernel-bitcode/kernel-bitcode.sh --run WORKDIR    # does it
```

**This script has not been run.** It is the recipe, written down so that the
run can be sized and started; the first run will show what has to change.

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
  (`vmlinux.a`) and switches `EXPORT_SYMBOL` off, so they should not be
  needed. That is the first thing the run will confirm or refute.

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

Estimates, not measurements:

| | Estimate | From |
|---|---|---|
| Download | 300 MB | One commit of the kernel, without history |
| Disk | 3 GB | Source 1.6 GB; objects and bitcode under 1 GB |
| Memory | 2 GB for compiling; 4 GB for the census | The census reads one file at a time, so it does not hold the kernel at once |
| Compiling | 1 CPU-hour | A no-MMU configuration built from tinyconfig is a few thousand files |
| With 2 CPUs | 30 to 60 minutes, more when the machine is busy | |
| With 16 CPUs | under 10 minutes | |
| Census | 5 to 15 minutes on one CPU | 262 functions of `lib/` take about 2 seconds to read and translate |

A machine with two CPUs can do this in about an hour. A larger machine is
worth it when the run is repeated (other configurations, other kernel
versions), or when the two CPUs are busy with something else.

## After the first run

Record in the [log](../../docs/log.md): how many objects became bitcode, which
did not and why, how long it took, and the head of the census. The next steps
of the plan are chosen from that list.
