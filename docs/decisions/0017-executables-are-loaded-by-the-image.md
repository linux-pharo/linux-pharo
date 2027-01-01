# 0017 Executables: the kernel asks the image to load them

- Date: 2027-01-01
- Status: Proposed; built, with the method file of
  [0021](0021-programs-as-method-files.md)
- Decided by: not decided; proposed while preparing the "a small init runs"
  stage ([plan](../design/plan.md))

## Context

The kernel will soon reach the point where it looks for `/init`. Something
has to be in the initramfs that `execve` accepts, and the same mechanism has
to carry the project to musl and busybox.

On this machine a program's code is not bytes in memory. It is methods in
the image, and only its variables and its stack are in the linear memory.
An executable file is therefore whatever the image can turn into methods.
Three forms were on the table:

1. **A method file**: the translator's output, produced at build time
   ([decision 0016](0016-the-method-file.md), [images.md](../design/images.md)). The
   design so far named this one.
2. **LLVM bitcode**: translated when the program is started. The image that
   runs the kernel must then hold the translator, the FFI and libLLVM.
3. **A program placed in advance**: its methods are put into the image when
   the image is built, at addresses fixed then; the file in the initramfs
   only names it. This is close to a flat binary, and it was the fallback
   named in [kernel-port.md](../design/kernel-port.md#user-space).

Measured against: how soon the small init runs; whether busybox can live on
it; and what is interesting and worth something to others, here that a
Linux program can be started from inside Pharo.

What exists today decides part of it. The kernel is translated in the same
image that runs it ([tools/boot](../../tools/boot)), so the translator is
always there. The method file exists for whole programs with their own
memory; the kind that is loaded at an address chosen at run time is
reserved and not designed ([decision 0016](0016-the-method-file.md)).

## Decision

**The kernel does not know the format of the code.** `arch/pharo` has one
loader (`binfmt_pharo`). It shows the start of the file to the image, and
the image says whether it can load it. If so, the kernel reads the file,
hands it to the image, allocates memory for the program's variables and for
its stack, and writes the arguments. The image makes the methods. The steps
are in [user-space.md](../design/user-space.md#starting-a-program).

**Two formats are executable**, told apart by their first four bytes:

| Format | Loaded by | When |
|---|---|---|
| Method file, the kind for executables (`LPMF`, kind 1) | The loader of method files; no translator needed | The format of record. Needed when the run image has no translator ([0003](0003-two-images.md)) |
| LLVM bitcode (`BC` 0xC0DE) | The translator, when the image holds it | Now. It is what `/init` is until the first format can be loaded at a chosen address |

An image without the translator answers "no" for bitcode, and `execve`
fails with `ENOEXEC` as for any unknown file.

**The image keeps what it loaded**, keyed by the content of the file: one
class per program. Starting the same program again makes a new instance,
not new methods. The handle the kernel gets names one loading, not the
file, so that two tasks loading the same file do not share it. A program whose class is already in the image when the
kernel boots is the same thing prepared earlier; form 3 above is this cache
filled at build time, not a third format.

**Code of an executable is independent of where its variables are.** That
is what lets one class serve every process that runs the program:

- the address of a variable is formed as "base of this process's variables
  plus offset", the base being a variable of the receiver;
- words in the initial data that hold addresses are listed in the file and
  adjusted when the data is copied to the process;
- function pointers are numbers in the program's own table and need
  nothing.

This is the form the method file's kind 1 should take. Until the translator
can produce it, bitcode is translated when the program starts, with the
address the kernel chose written into the methods as it is today, and such
a class serves one process.

## Why

- **The small init runs soonest this way.** Nothing new has to exist: a
  program compiled by clang for the borrowed triple
  ([0005](0005-borrow-the-wasm32-triple.md)) is already an executable.
  Built as proposed, with bitcode only, it ran: on 2027-01-01 the kernel
  started a small `/init` from its initramfs
  ([user-space.md](../design/user-space.md)). What was built then
  differed from the text above in one place: the image kept one class per
  file and address, and a program started again at another address was
  translated again. That is gone since
  [0021](0021-programs-as-method-files.md) was built: one class per file,
  and the method file's kind 1 exists.
- **busybox needs the shared class.** A shell starts the same binary again
  for almost every command. With addresses written into methods, every
  start would build some thousand methods again and run them cold; with
  the base in the receiver, a start copies the data and nothing else, and
  the machine code the JIT made stays valid. Linux without an MMU has the
  same split for the same reason: shared text, position-independent, with
  a base register for data (FDPIC, and `-msep-data` for flat binaries).
  Linux/Wasm requires position-independent executables as well
  ([binfmt_wasm.c](https://github.com/joelseverin/linux/blob/wasm-7.0/fs/binfmt_wasm.c)).
- **The picture is the one Pharo people already have.** A program is a
  class, a running process is an instance of it, a system call is a message
  to the kernel object. `ps` and the inspector show the same things.
- **Being able to run bitcode is worth keeping.** With the tool image,
  `clang -c -emit-llvm` followed by `chmod +x` is the whole toolchain. It
  is how programs will be tried while musl and busybox are ported, long
  before anyone packages them as method files.
- **The kernel side stays small and does not change** when the format
  does. The loader has no parser; what it needs from a file is two numbers
  the image answers (size and alignment of the variables).

## Options not taken

- **Only the method file.** Clean, but the small init would wait for the
  executable kind of the format, its relocations, and a change of the
  translator's addressing. None of that is needed to see `/init` print.
- **Only bitcode.** The run image could then never drop the translator and
  LLVM, which [0003](0003-two-images.md) wants.
- **Addresses fixed at build time** (form 3 as a format). One program per
  address range; a second copy of the same program cannot run. Fine for
  `/init`, a dead end at the first `vfork` in a shell. It remains
  available as a prefilled cache.
- **Patch addresses into the methods at load time** (a table "literal i of
  method m is base plus offset"). It keeps today's code, and the loader
  need not touch bytecode. But a class then belongs to one process: it
  costs a load of every method at every start, memory per process, and the
  JIT's work is thrown away with each process.
- **A memory of its own for every process** (one `ByteArray` each, as
  WebAssembly gives every instance its own memory). Programs would need no
  relocation at all and could not touch each other, which is attractive.
  But kernel and user would no longer share one memory: every access to
  user memory would go through the image, and mapping a file into two
  processes cannot be done with separate byte arrays. That is a port with
  an MMU made of software, a different project. (Taken up later, without
  the page tables:
  [0025](0025-a-memory-of-its-own-for-every-process.md).)
- **ELF, FDPIC, flat.** Formats for machine code; see
  [kernel-port.md](../design/kernel-port.md#user-space).
- **The loader in `fs/`** next to the other formats, where Linux/Wasm put
  its own. It is kept in `arch/pharo` so that generic files stay untouched
  ([0015](0015-arch-pharo-starts-from-mainline.md)); no architecture in
  v7.4 registers a format from its own directory, so this would move if
  the port were ever shown upstream.

## What this costs

- The translator has to learn the base-relative form (one more push and
  add where a variable's address is formed), and has to say which words of
  the data are addresses. Until then every start of a program translates
  it again, which is acceptable for an init of a few functions and not for
  busybox.
- Two formats to keep working, and a cache in the image that needs a rule
  for forgetting programs (not designed).
- The loader hands a whole file to the image, so the file is read into
  memory once per start, even when the class is already there. Hashing the
  content to find the class costs time proportional to the file.

## When to turn back

- If the base-relative form makes translated user code measurably slower
  than the kernel's own addressing in a way that matters for the shell:
  fall back to patching at load time, per process.
- If translating at `execve` inside a running kernel turns out to disturb
  it (it runs for seconds with interrupts not looked at): prepare the
  classes at build time, and keep translation at run time for development.

## Open

- ~~The executable kind of the method file~~: built, see
  [0021](0021-programs-as-method-files.md).
- How the image identifies a file it has loaded before without reading all
  of it (a hash in the header of a method file would do; bitcode has none).
- When a cached class is dropped.
