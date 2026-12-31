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
defines, or one the translator could not translate, stops the kernel with
its name when it is called; that is how the next thing to write is found.

It needs what llvm2pharo needs (a Pharo VM, the Pharo 15 image, libLLVM),
and clang 21 with `llvm-link` for the kernel's build.

[`build.sh`](../../build.sh) at the root of the repository does all of it
with the versions of `versions.lock` and then checks the boot log:
`expected-lines.txt` lists texts that the log has to contain. When the
kernel gets further, add the line that shows it there.
