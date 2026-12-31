# Images and the method file

Which Pharo image does the translating, which one runs the kernel, and what
is handed from one to the other.

This is a working plan
([decision 0003](../decisions/0003-two-images.md)), and apart from the
measurements it is **not verified**: the method file format is not designed,
there is no loader, and today translated methods run in the image that
translated them.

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
(<https://files.pharo.org/image/150/>); it has not been measured or
inspected yet.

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

The tool writes its result in a small format of its own, and the loader in
the run image turns it into `CompiledMethod`s in a class. Per function it
would hold:

- the selector, and the numbers of arguments and temporaries;
- the literals and the bytecode;
- the places to patch once layout is known: addresses of globals, function
  numbers.

The loader does not use the compiler; a few hundred lines are expected to be
enough.

The same format is meant to serve two more purposes:

- **The executable format for user programs.** A program is translated at
  build time and stored in the initramfs; at `execve` the kernel hands it to
  the loader ([kernel-port.md](kernel-port.md#user-space)). The run image
  then never needs the translator.
- **The output of an LLVM backend,** if one is ever written
  ([decision 0002](../decisions/0002-llvm-backend-later.md)).

Seen this way, the boundary between tool and run image is the machine's
object and executable format.

An open point the format has to settle: methods are encoded either for a VM
with the project's instructions or for a released VM
([vm-changes.md](vm-changes.md#choosing-the-encoding)), and that choice is
made when a method is created. A method file therefore either carries both
encodings, or carries something slightly more abstract than final bytecode
that the loader finishes for the VM it finds itself on. This has not been
decided; the options are listed with the other
[open questions](../decisions/README.md#not-decided-yet).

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
  image for everything and split when the kernel boots. This is the current
  state.
- If the minimal image lacks classes the Pharo side of the kernel needs
  (files, standard input, clock): load what is missing, or go back to the
  full image.
