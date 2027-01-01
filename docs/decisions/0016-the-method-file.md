# 0016 The method file: final bytecode, the portable encoding always there

- Date: 2027-01-01
- Status: Working plan (proposed during development and implemented in
  llvm2pharo; it stands until the maintainer says otherwise)

## Context

A translated program has to get from the image that translated it to an
image that only runs it ([0003](0003-two-images.md)). Until now it did not:
the kernel ran in the tool image, next to the FFI and the bindings to LLVM.

Two things were open. The first was the form of the file. The second was
listed among the open questions: the run image has no translator, yet how a
method is best encoded depends on the VM, because a VM with this project's
instructions runs code that a released VM rejects as unknown bytecode
([0006](0006-change-the-vm-too.md)). Three ways out were on the table: the
file carries both encodings; the file carries something just above bytecode
and the loader finishes it for the VM it runs on; one file per kind of VM.
The recommendation then was the second. Writing the loader changed it.

## Decision

**The file holds finished methods.** For every function: its selector, the
numbers of arguments and temporaries, whether it needs the large frame, its
literals, and its Sista V1 bytecode, byte for byte as the translator made
it. The loader copies; it never assembles, patches or rewrites code. That
keeps it to one class of about 500 lines that needs no compiler, and it is
why the loader could be checked by comparing every loaded method with its
original.

**Every file runs on every VM.** A file always has the portable code of
every method: plain Sista V1. Beside it, a file may have code for other,
named instruction sets, holding only the methods that are better encoded
with them. The loader installs the portable methods, then replaces those for
which the VM it runs on has something better, and skips what the VM lacks.
Today the portable set is the only one that exists; the mechanism is tested
with an invented one.

**What else is in the file.** A header of 24 bytes at fixed places (the
letters `LPMF`, the version of the format, the kind of file, the size of the
linear memory), so that a reader which knows nothing else, such as the
kernel deciding whether a file is an executable, can stop there. Then
sections, each with a four-letter tag and its length:

| Section | Holds |
|---|---|
| `info` | Where the file comes from; for people |
| `MACH` | The name of the class the program expects above it (the host) |
| `NEED` | The selectors that class must understand, each with what it stands for: functions the program declares without defining, intrinsics and assembly left to the host |
| `MEMO` | The linear memory as it is before the program runs, without its zeros: runs of address, length, bytes |
| `FUNC` | The function table: the selector of function 1, 2, 3, ... A function pointer is such a number |
| `NAME` | For every function with a name in the source: the name, its selector, the widths of its parameters and result |
| `CODE` | The name of an instruction set, then methods |
| `END.` | A checksum of everything before it |

A literal is an integer of any size, a symbol, a string or an array. The two
literals every Pharo method ends with, its selector and its class, are not
in the file; the loader supplies them.

**A damaged or unsuitable file is refused by name.** The loader says which
of these it met: not a method file; a newer version of the format; another
kind of file; a file that ends early; a checksum that does not match; a
section it does not know (unless its tag is in lower case, which marks a
section that may be skipped); a method that cannot be a method, and which
one; selectors the host class does not understand, which ones, and what each
stands for.

**The version** is raised whenever a file written before a change could be
read wrongly after it. A new section that old loaders may skip does not
need a new version.

The exact layout is the class comment of `L2PMethodFileFormat` in
[llvm2pharo](https://github.com/linux-pharo/llvm2pharo), which the writer
and the loader both use. The shape of images and what was measured is in
[design/images.md](../design/images.md).

## Options not taken

- **The loader finishes the code for its VM** (the earlier recommendation).
  Instructions of different lengths move every jump after them, so the file
  would have to carry code with symbolic jumps and the run image an
  assembler for it. The translator already has that assembler; with this
  option the run image would get a second one, and loaded methods could no
  longer be compared with the originals.
- **One file per kind of VM.** Two artifacts to keep in step for every
  program, and a user who has the wrong one gets "unknown bytecode" instead
  of a slower run.
- **A general object serializer.** It would tie the file to the shapes of
  Pharo's own classes, and nothing outside Pharo could read even its first
  bytes.
- **No file: keep running in the tool image**, or save the tool image with
  the program in it. That is what happened until now. It stays useful while
  developing; the image it produces is several times larger and carries the
  translator.

## What this costs

- A method that has a better encoding is in the file twice.
- The file is tied to Pharo's method format (Sista V1, the limits of a
  method header). It is not an interchange format between Smalltalks.
- An image saved after loading on a VM with more instructions holds those
  methods, and a released VM cannot run that image. The method file is the
  thing to distribute; an image made from it is a cache for one kind of VM.
- A file of kind 0 is a whole program at fixed addresses. An executable for
  user space needs its data placed at load time; kind 1 is set aside for
  that and is not designed here. It was designed and built later
  ([0021](0021-programs-as-method-files.md)): the header also says how
  large the data is, what alignment it needs and where it was laid out,
  and a section `RELO` lists the words of the data that hold addresses.
  Files of kind 0 did not change.

## When to turn back

- If the code for added instruction sets turns out to differ in most
  methods, so that files double in size: write one file per VM after all,
  with the same format.
- If the loader needs to change code after all (for example to place an
  executable's data), that is a new kind of file with its own rules, not a
  reason to make kind 0 relocatable.
