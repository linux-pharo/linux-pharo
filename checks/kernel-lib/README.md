# checks/kernel-lib

Checks the translator (llvm2pharo) against real kernel code: files of the
Linux kernel's `lib/` are compiled to LLVM bitcode, translated to Pharo
methods, and compared with a reference run of the same bitcode as WebAssembly.

```sh
KERNEL_SRC=/path/to/linux LLVM2PHARO=/path/to/llvm2pharo PHARO_VM=/path/to/pharo ./run.sh
```

The kernel's source is not copied here. It is read from `KERNEL_SRC`, which
is never written to. Everything in this directory is GPL-2.0-only, because it
is compiled and linked with the kernel's files.

## What is compared

`files.txt` lists the kernel files (strings, sorting, number parsing,
`vsnprintf` and `sscanf`, hex dumps, CRCs, 64-bit division, bitmaps).
`drivers.c` holds one function per area. Each takes a few integers, builds
its inputs from them (strings, arrays, lists), calls the kernel functions and
folds everything they answered into one integer. `drivers.cases` lists those
functions; each is called 1,000 times with generated arguments, on the
reference and on the translation, and the answers must be equal.

The calls are made twice: with the kernel's own `memcpy`, `memmove` and
`memset`, and with these three taken out of the module, so that the machine
answers them ([src/LinuxPharo-Machine](../../src/LinuxPharo-Machine)), as it
does for `arch/pharo`. `check_blocks` is about them alone: overlapping moves
by every distance from 16 down to 16 up, lengths from 0 to 199, and what the
functions return.

`not-yet.txt` lists functions the translator does not handle yet; they are
taken out of the module before it is translated.

## How the files are compiled without the kernel's build system

There is no `arch/pharo` yet, so there is nothing for Kbuild to build.
`compile.sh` calls clang directly, for the `wasm32` triple, with the flags the
kernel's Makefile sets for every file, and finds headers in three places:

1. `shim/`: the few headers an architecture must provide itself, written here
   for a 32-bit machine with one CPU and no MMU, and a hand-written
   `generated/autoconf.h`. These are the first lines of what `arch/pharo` will
   need.
2. Wrappers `asm/X.h` for every `include/asm-generic/X.h`, generated into the
   build directory the way Kbuild's `generic-y` does, and the headers Kbuild
   generates (`timeconst.h`, `bounds.h`, the CRC table).
3. The kernel's own `include/`.

Found on the way:

- An unpatched clang compiles these files for `wasm32` once `EXPORT_SYMBOL` is
  switched off (`-D__DISABLE_EXPORTS`): its assembler directives are what the
  wasm assembler rejects.
- The kernel needs `-fms-extensions` (it embeds tagged structs anonymously).
- A `generated/` directory left in the kernel tree by another build is picked
  up silently; the generated headers must come from the build directory. One
  of them, `rq-offsets.h`, is an offset into the scheduler's run queue; it is
  a placeholder in `shim/`, because nothing compiled here runs the code that
  uses it.
- From a clean tree the check needs `include/`, `lib/`, `mm/`, `kernel/` and
  the top `Makefile` (about 100 MB of the kernel's source).
