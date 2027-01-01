# tools/boot

Translates a kernel built with `ARCH=pharo` and calls its `start_kernel`
inside a Pharo image. The kernel's console is the standard output.

```sh
tools/boot/build.sh KERNEL BUILD       # KERNEL: linux-pharo/linux, branch pharo-7.4
LLVM2PHARO=/path/to/llvm2pharo tools/boot/boot.sh BUILD "the kernel command line"
```

`build.sh` runs the two steps of the kernel's own build,
`make ARCH=pharo LLVM=1 O=BUILD tinyconfig` and `... vmlinux.bc`.
`fresh.sh WORK` does everything on a machine that has nothing yet: it
fetches the kernel (and the Pharo VM and image, through llvm2pharo), builds
and boots. That is the form used on rented CPUs
([decision 0014](../../docs/decisions/0014-where-heavy-work-runs.md)): on
16 arm64 cores a round takes two to three minutes, most of it the boot.

`vmlinux.bc` is the whole kernel as one LLVM bitcode module, and
`arch/pharo/kernel/vmlinux.sections` is the table that tells the translator
where the kernel's variables go in memory; both come out of the kernel's
build. `boot.sh` loads llvm2pharo and the classes of [`src/`](../../src) into
an image that is not saved, translates every function to a method, and sends
`boot` to the machine.

What the kernel asks of its host arrives as messages to `LPKernelMachine`
(`src/LinuxPharo-Kernel`): a C function that `arch/pharo` declares without a
body, such as `pharo_host_console_write`, is the method
`fn_pharo_host_console_write:_:` there.

When the kernel stops with an error, the script prints the error and the C
functions that were running, innermost first. A function that nothing
defines stops the kernel with its name when it is called, and an
instruction the translator could not translate stops it when the function
gets there; that is how the next thing to write is found. The line that
says how many functions were translated counts both kinds of function that
are not whole, those that stop at such an instruction and those that could
not be translated at all, and names each with what it lacks.

It needs what llvm2pharo needs (a Pharo VM, the Pharo 15 image, libLLVM),
and clang 21 with `llvm-link` for the kernel's build.

## Without the translator

```sh
LLVM2PHARO=/path/to/llvm2pharo tools/boot/run-image.sh BUILD vmlinux.image
tools/boot/run.sh vmlinux.image "the kernel command line"
```

`run-image.sh` translates the kernel once, writes it to a method file
(`vmlinux.lpmf`, next to the image) and loads that file and the classes of
`src/` into Pharo's minimal image, which has no FFI and nothing of LLVM.
`run.sh` calls `start_kernel` in the saved image: it needs a Pharo VM and
the image, and starts in a few hundredths of a second. The console is the
same as with `boot.sh`
([measured](../../docs/design/images.md#the-boot-in-both-images)).

A function that the kernel declares and nothing defines stops `boot.sh`
only when it is called. The loader of method files would stop before the
boot; `run-image.sh` tells it not to, and both boots print the names of
such functions before they call `start_kernel`.

The run image cannot translate, so the programs of its initramfs have to be
method files as well: `METHOD_FILES=1` of
[`tools/user/build.sh`](../user/build.sh) packs them that way, and
`INPUT` of `run.sh` types on the console as it does for `boot.sh`. With
that the run image starts `/init`, the programs and the shell
([images.md](../../docs/design/images.md#an-init-and-a-shell-in-the-run-image)).
`METHOD_FILES=1 ./build.sh boot` at the root does both steps and checks
the same lines.

[`build.sh`](../../build.sh) at the root of the repository does all of it
with the versions of `versions.lock` and then checks the boot log:
`expected-lines.txt` lists texts that the log has to contain. When the
kernel gets further, add the line that shows it there.
