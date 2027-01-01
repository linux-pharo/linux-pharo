# Images and the method file

Which Pharo image does the translating, which one runs the kernel, and what
is handed from one to the other.

The two images are a working plan
([decision 0003](../decisions/0003-two-images.md)), and so is the file
between them ([decision 0016](../decisions/0016-the-method-file.md)). The
writer and the loader of that file exist in llvm2pharo, and **the kernel
boots in Pharo's minimal image and runs its programs there**: an init, the
programs it starts and the shell of busybox, all of them loaded from method
files, with no translator, no FFI and no LLVM in the image
([below](#an-init-and-a-shell-in-the-run-image)). The check in CI boots
both ways, in the tool image and in the run image.

## Two images

The translator needs libLLVM, therefore the FFI, therefore the full Pharo
image. The translated kernel needs none of that.

Measured, roughly ([measurements](../measurements.md#image-weight)):

| Image | Size | Classes | Start and evaluate one expression | Peak memory |
|---|---|---|---|---|
| Full image | 60 MB, plus 46 MB of sources | 11,026 | 3.5 to 4.4 s | 96 to 98 MB |
| Minimal image published by Pharo (the stage with Metacello) | 8.4 MB | 1,112 | 0.17 to 0.36 s | 22 to 24 MB |

These are Pharo 14 images. The project's base is now Pharo 15
([decision 0012](../decisions/0012-build-on-pharo-15.md)), for which a
minimal image is published in the same way
(<https://files.pharo.org/image/150/>). That one, build 394, is 8.9 MB and
is what the run images below are made from. It has the compiler, Metacello,
`File` and `Stdio`; it has no FFI, no `OSEnvironment` (so it cannot read
environment variables), and its `st` command evaluates one file.

Checked in the minimal image (Pharo 14): it has the compiler, `OCIRBuilder`,
`EncoderForSistaV1`, `Process`, `Semaphore` and `Stdio`. It has no FFI
(UnifiedFFI) and no Iceberg.

The plan:

- **Tool image:** the full image. It loads libLLVM, reads bitcode and
  translates. It is not needed at run time.
- **Run image:** the minimal image plus the Pharo side of the kernel
  (memory, tasks, interrupts, clock, console) and a loader for method files.
  No FFI, no LLVM. Saved with the kernel loaded, it is the `vmlinux`.

## The method file

The tool writes a translated program to one file, and the loader in the run
image turns it back into a class with one method per function. What the
file holds, and why it holds finished bytecode with the portable encoding
always present, is [decision 0016](../decisions/0016-the-method-file.md).
The exact layout is the class comment of `L2PMethodFileFormat` in
llvm2pharo.

In short: a header of 24 bytes at fixed places, then sections for the host
class the program expects, the selectors it needs from that class, the
non-zero parts of the linear memory, the function table, the names and
signatures of the functions, the methods, and a checksum. The loader is one
class of about 500 lines. It uses no compiler: it makes each method from the
numbers in its header, its literals and its bytes. In the tool image, every
method it makes is equal to the one that was written (header, literals,
bytecode), which is a test.

A file is of one of two kinds, named in its header:

- **Kind 0, a whole program at fixed addresses**, with a linear memory of
  its own. The kernel is one.
- **Kind 1, a program whose data is placed when it is loaded**: the
  executable format for user programs
  ([decision 0017](../decisions/0017-executables-are-loaded-by-the-image.md),
  [decision 0021](../decisions/0021-programs-as-method-files.md)). Its
  methods hold no address of the program's variables; they add a base that
  every running copy has for itself. The header says how large the data
  is, what alignment it needs and where it was laid out, and one more
  section lists the words of the data that hold addresses, which whoever
  places the data adjusts. One class made from such a file serves every
  process that runs the program.

The same format is meant to serve one more purpose, which does not exist:
**the output of an LLVM backend,** if one is ever written
([decision 0002](../decisions/0002-llvm-backend-later.md)).

The kernel's boot has both forms. A boot script makes a machine class and
sends it `new`, a command line and `boot`; where the class comes from is
the only difference:

```sh
tools/boot/boot.sh BUILD "command line"        # translate in the tool image, boot there
tools/boot/run-image.sh BUILD vmlinux.image    # translate once, write the method file, load it into the minimal image
tools/boot/run.sh vmlinux.image "command line" # boot the saved image: no translator, no LLVM, no FFI
METHOD_FILES=1 ./build.sh boot                 # all of it: the programs as method files too, booted in the run image, checked
```

`run-image.sh` loads the classes of [`src/`](../../src) into the minimal
image and puts the kernel's class under `LPKernelMachine`, as the tool
image does.

## Measured

On a rented machine (arm64, 4 cores, nothing else running) on 2027-01-01,
with Pharo 15 build 394 and the project's VM
(`linux-pharo-20270101-884efbe`).

| Program | Functions | Translating | Method file | Writing it | Loading it in the minimal image | Run image |
|---|---|---|---|---|---|---|
| The kernel's `lib/` check ([checks/kernel-lib](../../checks/kernel-lib/README.md)) | 262 | 1.4 s | 146 kB | 7 ms | 32 ms | 9.2 MB |
| The Linux/Wasm kernel, as counted before | 9,751 | 39.3 s | 5.2 MB (1.7 MB compressed with zstd) | 0.3 s | 1.1 s | 16.9 MB |
| The kernel built for `arch/pharo` | 6,242 | 17.6 to 18.4 s | 2.5 MB (0.8 MB compressed with zstd) | 0.15 to 0.16 s | 0.74 to 0.95 s | 13.4 MB |

- The minimal image itself is 8.9 MB, the tool image 64 MB. Loading the
  loader's two packages into the minimal image takes 0.15 to 0.17 s; making
  the kernel's run image from the method file takes 1.2 to 1.5 s in all.
- The method file of the `arch/pharo` kernel is as large as its bitcode
  (2.53 MB and 2.52 MB).
- A machine class keeps the bytes of the program's variables and the size
  of the linear memory, not the memory: the 64 MiB of the `arch/pharo`
  kernel are made when a machine is. The run image of the Linux/Wasm kernel
  was 18.6 MB before that.
- In the `lib/` check all 17,000 calls answer like the reference in the run
  image, the same in two runs of the reopened image, as they do in the tool
  image.
- The Linux/Wasm kernel has no host class, so it was loaded with the option
  that accepts missing selectors; loaded strictly, the loader stops and
  names all 123 (117 functions the kernel declares without defining, 6
  intrinsics of WebAssembly).

### The boot in both images

The `arch/pharo` kernel of that day (`linux` at `1636b6985`, llvm2pharo at
`ce38c01`), which boots to the search for an init and stops in the panic
that ends it. Each boot was started from a shell and its output read
through a pipe by a program that noted when each line arrived; the times
are from the start of the VM. The single boots are in
[measurements](../measurements.md#the-kernel-in-the-run-image).

| | Tool image, 4 boots | Run image, 6 boots |
|---|---|---|
| Until `start_kernel` is called | 19.1 to 21.2 s: loading the translator, reading the bitcode, translating | 0.032 to 0.039 s |
| From there to `Run /sbin/init as init process` | 80 to 82 ms | 86 to 91 ms |
| From there to the end of the output | 84 to 88 ms | 90 to 95 ms |
| The whole boot | 19.2 to 21.3 s | 0.12 to 0.13 s |

- **The consoles are the same.** With an empty command line and with
  `console=pharo`, two boots in the tool image and three in the run image
  print the same 45 lines each, from `calling start_kernel` to the C
  functions that were running at the panic. The one line left out of the
  comparison is the tool's own about how long translating took.
- The kernel itself is not faster in either image; the run image is a few
  milliseconds slower over these 0.09 s, and what that comes from was not
  looked into. What the run image saves is the translating.
- A method file written on that machine was loaded and booted on another
  arm64 machine, with the same 45 lines.
- That kernel declares three functions that nothing defines (`arch_ptrace`,
  `ptrace_disable`, `syscall_get_arch`). The loader, which checks before
  running, stops and names them when asked to load strictly. `run-image.sh`
  loads without that check and lists them, and both boot scripts name them
  before `start_kernel` is called, so that a call of one does not come as a
  surprise (`L2PMachine class>>missingSelectors`). That line was not yet
  printed in the boots counted above.

### The kernel that runs an init

The kernel of later that day (`linux` at `6ee973586`, llvm2pharo at
`1a1d59f`; 6,878 functions) unpacks an initramfs and starts `/init`, a
small program in bitcode. Same machine, same way of measuring.

| | Tool image, 4 boots | Run image, 6 boots |
|---|---|---|
| Until `start_kernel` is called | 20.1 to 20.7 s | 0.043 to 0.051 s |
| From there to `Run /init as init process` | 88 to 104 ms | 87 to 89 ms |
| From there to the first line the init prints | 20 to 22 ms | it does not start |

- Up to `Run /init as init process` the ten boots print the same lines.
  One of them, printed by another kernel thread while the initramfs is
  unpacked, is a line earlier or later from boot to boot, in the tool image
  as well.
- In the tool image the init runs and exits. In the run image the boot
  ends where the kernel asks the image to load `/init`
  (`pharo_host_exec_load`), with the name of a class of the translator
  that is not there.
- This kernel defines every function it declares, and its method file
  loads strictly as well.
- The method file is 2.7 MB (0.87 MB compressed with zstd), the run image
  13.7 MB; translating took 18.7 s, writing the file 0.15 s, loading it
  0.84 to 1.14 s. `run-image.sh` did all of it in 23.7 s.

### An init and a shell in the run image

On 2027-01-01 the run image started user programs
([0021](../decisions/0021-programs-as-method-files.md)). The kernel is a
build of `arch/pharo` with 7,465 functions; its method file is 2.94 MB and
the run image with it 14.0 MB. The programs are the ones the boot in CI
runs ([tools/user](../../tools/user/README.md)), each translated once and
written as a method file of kind 1:

| Program | Functions | Bitcode | Method file | Data | Words of it that hold addresses |
|---|---|---|---|---|---|
| `init`, without a C library | 1 | 4.3 kB | 1.1 kB | 109 bytes | 0 |
| `hello`, with musl | 48 | 42.1 kB | 32.4 kB | 4,372 bytes | 2 |
| `tests`, which runs the others | 58 | 46.1 kB | 35.1 kB | 4,532 bytes | 10 |
| busybox 1.38.0 | 668 | 445 kB | 369 kB | 27,012 bytes | 49 |

- With these in the initramfs, the run image prints what the tool image
  prints with bitcode: `/init`, then `/tests`, which starts `hello`,
  `signals`, `jump`, `spawn`, `fork`, `alarm` and `echo`, the two shell
  scripts and a busybox shell that takes typed commands, and ends with
  `tests: 10 programs, 0 failed`. All 39 lines that the check in CI looks
  for ([expected-lines.txt](../../tools/boot/expected-lines.txt)) are
  there.
- Started with `rdinit=/bin/sh`, the run image is at the shell's prompt
  after 0.14 s on a rented arm64 machine and after 0.25 s on an x86_64 one
  (medians of five). The tool image needs 3.2 and 2.6 s there, most of it
  for translating busybox.
- A file is loaded once. Every later start of the same program, at any
  address, copies its data and adjusts the listed words
  ([measurements](../measurements.md#programs-as-method-files)).

## What the run image cannot do

- **Run bitcode.** A program that arrives as bitcode is not a program
  there: the image says so and `execve` fails with `ENOEXEC`, as for any
  unknown file. Programs are made into method files where the translator
  is ([`tools/user/method-files.sh`](../../tools/user/method-files.sh)).

Four things stopped it before and do not any more. It could not start a user
program: the image translated executables from bitcode when they were started,
and the run image has no translator. Executables are method files now
([0021](../decisions/0021-programs-as-method-files.md)). It was not made by
`build.sh`, which now makes and boots it with `METHOD_FILES=1`. Storing a
64-bit value beyond the SmallInteger range failed, because the VM's primitives
for it refuse such a value and Pharo's fallback goes through the FFI, which the
minimal image lacks: 15,949 of the 17,000 calls of the `lib/` check answered
like the reference. The runtime now brings a store of its own for images
without the FFI (`L2PMemoryBackend`). And a machine class held the whole linear
memory, 64 MiB for this kernel, which a saved image would have carried.

## Options that were considered

- **Load the FFI into the minimal image and use one image.** The minimal
  image has Metacello, so this should be possible. The run image would then
  carry FFI and LLVM bindings. The size after loading was not measured.
- **Write the image file directly from the tool,** starting from the minimal
  image. This is close to how Pharo bootstraps its own images, but the tool
  would have to lay out object memory itself.
- **Strip the run image further.** If the loader does not need the compiler,
  the compiler and Metacello could go. That also removes the ability to
  evaluate expressions inside the image for inspection, so it waits until
  the kernel boots.
- **Use an earlier bootstrap stage.** Only the Metacello stage and the full
  image are published for download; earlier stages would mean running
  Pharo's bootstrap ourselves.

## When to turn back

- If the format and the loader hold up the translator: develop with one full
  image for everything and split when the kernel boots. The kernel is still
  developed in the full image; the run image is made from it afterwards.
- If the minimal image lacks classes the Pharo side of the kernel needs
  (files, standard input, clock): load what is missing, or go back to the
  full image.
