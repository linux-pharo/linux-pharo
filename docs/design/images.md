# Images and the method file

Which Pharo image does the translating, which one runs the kernel, and what
is handed from one to the other.

The two images are a working plan
([decision 0003](../decisions/0003-two-images.md)), and so is the file
between them ([decision 0016](../decisions/0016-the-method-file.md)). The
writer and the loader of that file exist, in llvm2pharo on the branch
`method-file`, and a program does travel to Pharo's minimal image and run
there. **A kernel does not run there yet**: what stops it is listed under
"What stops the run image today". The kernel still boots in the tool image.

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

The same format is meant to serve two more purposes, neither of which
exists:

- **The executable format for user programs**
  ([decision 0017](../decisions/0017-executables-are-loaded-by-the-image.md)).
  A file as it is today is a whole program at fixed addresses (kind 0 in
  the header). An executable needs its data placed when it is loaded; kind 1
  is set aside for that.
- **The output of an LLVM backend,** if one is ever written
  ([decision 0002](../decisions/0002-llvm-backend-later.md)).

How the kernel's boot is to switch over: the boot script makes a machine
class and sends it `new`, a command line and `boot`. Where the class comes
from is the only line that changes, from translating bitcode to loading a
method file under the same host class.

## Measured

On a rented machine (arm64, 4 cores, nothing else running), one run each,
on 2027-01-01, with Pharo 15 build 394 and the project's VM.

| Program | Functions | Translating | Method file | Writing it | Loading it in the minimal image | Run image |
|---|---|---|---|---|---|---|
| The kernel's `lib/` check ([checks/kernel-lib](../../checks/kernel-lib/README.md)) | 262 | 1.5 s | 163 kB | 14 ms | 28 ms | 10.2 MB |
| The Linux/Wasm kernel, as counted before | 9,751 | 37.1 s | 5.8 MB (1.8 MB compressed with zstd) | 0.6 s | 1.1 s | 18.6 MB |
| The kernel built for `arch/pharo` | 6,193 | 19.2 s | 2.7 MB | 0.6 s | not loaded (below) | |

- The minimal image itself is 8.9 MB. Loading the loader's two packages
  into it takes 0.13 s.
- The tool image with the Linux/Wasm kernel saved in it is 215 MB (the tool
  image alone is 64 MB): more than ten times the run image.
- Opening the saved run image of the Linux/Wasm kernel and asking its class
  for one selector takes 0.04 s.
- That kernel has no host class, so it was loaded with the option that
  accepts missing selectors; loaded strictly, the loader stops and names all
  123 (117 functions the kernel declares without defining, 6 intrinsics of
  WebAssembly).

## What stops the run image today

- **Storing a 64-bit value that is not a SmallInteger.** The VM's primitives
  that store 64 bits into a `ByteArray` (622 and 623) reject a value outside
  the SmallInteger range, and Pharo's fallback for that case goes through
  the FFI. The tool image has the FFI, so nobody noticed; the minimal image
  has none, and the store fails. In the `lib/` check, 15,949 of the 17,000
  calls answer like the reference in the run image, the same in two runs of
  the reopened image; 14 of the 17 driver functions agree on every call, and
  the first differing call of each of the other three fails with exactly
  this error. In the tool image all 17,000 agree. The fix belongs in the VM
  (accept every value that fits in 64 bits) or in the machine class (a store
  that needs no FFI); it is not in the method file.
- **The host class of the `arch/pharo` kernel lacks three functions** the
  kernel declares (`arch_ptrace`, `ptrace_disable`, `syscall_get_arch`). The
  translator leaves them to the host, the tool image never notices because
  they are never called, and the loader, which checks before running, stops
  and names them. Either the host class gets them, or the boot loads with
  the option that accepts missing selectors.
- **The linear memory is kept whole in the class.** A machine class holds
  the initial memory as one `ByteArray` of the full size, 64 MiB for the
  `arch/pharo` kernel, although the file stores only the 2.7 MB that are not
  zero. A saved run image would carry all of it.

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
  developed that way.
- If the minimal image lacks classes the Pharo side of the kernel needs
  (files, standard input, clock): load what is missing, or go back to the
  full image.
