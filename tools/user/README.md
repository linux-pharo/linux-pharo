# User programs

Programs for the Linux that runs in the image, and what builds and tries
them. What a program and the kernel agree on is in
[docs/design/user-space.md](../../docs/design/user-space.md).

An executable for this machine is LLVM bitcode with a function `_start`:
the image translates it when the kernel first starts it. Nothing is linked
into machine code, so "linking" is joining bitcode files. An image that
only runs has no translator; for it, `method-files.sh` turns each
executable into a method file, the same program as finished methods.

| File | What it is |
|---|---|
| `init.c` | The smallest `/init`: no C library, three system calls. Prints its arguments and its environment, then becomes `/tests` when there is one |
| `hello.c` | The first program with a C library: one `printf` with conversions, a constructor and a destructor |
| `signals.c` | Signal handlers: one and three arguments, blocked signals, a handler inside a handler, system calls that a signal ends or that go on after it |
| `jump.c` | `setjmp` and `longjmp`: from several calls deep, from a loop, out of a signal handler |
| `spawn.c` | A second process: `vfork` with a child that exits, one that becomes another program, and `posix_spawn` |
| `fork.c` | `fork`: what the child writes stays with the child; a child that becomes another program, a child of a child, eight children at once, 200 one after the other |
| `fault.c` | What cannot be done: a load, a store and a call outside of the process's memory, a stack used up, a division by zero, a trap; each ends its process only. Then handlers for it, and system calls with such an address. `/fault write` does one of them |
| `threads.c` | POSIX threads: every line it prints is the same on every Linux, so it can be compared with the same file built for the machine you are at. `/threads mutex` runs one part |
| `replace.c`, `first.c`, `second.c` | A file that holds another program than it did: written over, renamed, removed and made again, with the clock set back. The kernel does not read a file again that it started before, and must not start the old program |
| `alarm.c` | A loop without system calls that an alarm ends |
| `echo.c` | Reads a line from the console and prints it back |
| `tests.c` | Runs the programs above one after the other as children, then the script and the shell below |
| `shell.sh` | A script for the busybox shell: mounts `/proc`, lists it, a pipe, command substitution, `case` with a single star |
| `forks.sh` | A script for busybox's `ash`, the shell that needs `fork`: a subshell, a pipe, command substitution, commands in the background, `wait`, 200 subshells |
| `faults.sh` | A script for `ash` in which programs fail: what the shell says and the exit status (139), and that a process in the background goes on |
| `typed.txt` | What is typed on the console for a boot that is checked: the line for `echo`, then commands for the shell |
| `program.sh` | Compiles one program |
| `build.sh` | Compiles the programs, and packs them into an initramfs |
| `musl.sh` | Builds the C library, musl with its port to this machine, as bitcode |
| `busybox.sh`, `busybox.config` | Build busybox, unchanged, as bitcode: the hush shell for a kernel without an MMU and a few commands, `awk` among them |
| `busybox-fork.config` | The configuration of a second busybox, `/bin/busybox-fork`, built as for a kernel with `fork`: `ash` (`/bin/ash`) and the same few commands |
| `mruby.sh`, `mruby_config.rb` | Build mruby, unchanged, as bitcode: `mruby` and `mirb`, and next to them the same mruby for the machine that builds |
| `link.py` | Joins a program's bitcode files with `crt1.o` and the members of `libc.a` it needs, and drops what nothing reaches |
| `method-files.sh`, `method-files.st` | Turn executables from bitcode into method files, which an image without the translator loads |
| `run.sh`, `run.st` | Run a program without a kernel, on a stand-in that answers a few system calls (`LPFakeKernel`) |
| `pair.sh`, `pair.st` | Run one program twice at the same time without a kernel, as two processes of one class with their variables in different places, and compare what they print |

## Without a kernel

```sh
tools/user/build.sh out
LLVM2PHARO=/path/to/llvm2pharo tools/user/run.sh out/init one two
```

With the C library ([musl-pharo](https://github.com/linux-pharo/musl-pharo), branch `pharo`):

```sh
tools/user/musl.sh /path/to/musl-pharo out/musl
MUSL=out/musl tools/user/build.sh out
LLVM2PHARO=/path/to/llvm2pharo tools/user/run.sh out/hello
```

`LINUX_PHARO_TRACE=1` prints every system call the program makes.

A file is translated once, into one class, and every process that runs it
is an instance of that class: the methods take the addresses of the
program's variables from the process
([decision 0021](../../docs/decisions/0021-programs-as-method-files.md)).
`pair.sh` checks that on any program that needs no more than the stand-in
gives:

```sh
LLVM2PHARO=/path/to/llvm2pharo tools/user/pair.sh out/jump
```

## Under the kernel

`build.sh` writes `out/initramfs.cpio` when `LINUX` names a kernel tree:
the small init as `/init`; when `MUSL` is set, the C programs next to it,
which `/tests` runs when the small init has become it; and when `BUSYBOX`
is set, `/bin/busybox` with a link for each of its commands and the script
`/shell`. `INIT=hello` makes one C program the `/init` itself. The
top-level `build.sh` does all of this for the versions in `versions.lock`.
The boot scripts take the archive as `INITRD` and what is typed as `INPUT`
([tools/boot](../boot)).

```sh
tools/user/busybox.sh /path/to/busybox out/musl out/busybox
MUSL=out/musl BUSYBOX=out/busybox LINUX=/path/to/linux tools/user/build.sh out
INITRD=out/initramfs.cpio INPUT=tools/user/typed.txt \
	LLVM2PHARO=/path/to/llvm2pharo tools/boot/boot.sh BUILD console=pharo
```

With `METHOD_FILES=1` (and `LLVM2PHARO`) the archive holds every program
as a method file. That is the archive for the run image, Pharo's minimal
image with the kernel loaded and no translator in it:

```sh
MUSL=out/musl BUSYBOX=out/busybox LINUX=/path/to/linux METHOD_FILES=1 \
	LLVM2PHARO=/path/to/llvm2pharo tools/user/build.sh out
LLVM2PHARO=/path/to/llvm2pharo tools/boot/run-image.sh BUILD vmlinux.image
INITRD=out/initramfs.cpio INPUT=tools/user/typed.txt \
	LLVM2PHARO=/path/to/llvm2pharo tools/boot/run.sh vmlinux.image console=pharo
```

Both kinds of file run in the image that holds the translator, and
`run.sh` and `pair.sh` of this directory take either.

For a shell to type into, start the kernel from a terminal without `INPUT`
and with `-- /bin/ash` after `console=pharo`, or `-- /bin/sh` for the shell
that starts its children with `vfork` only: the small `/init` mounts `/dev`
and becomes the program that follows `--`. busybox is the release
that `versions.lock` names, from
[a mirror of its repository](https://github.com/mirror/busybox); nothing
in it is changed.

## mruby

```sh
tools/user/mruby.sh /path/to/mruby out/musl out/mruby
MUSL=out/musl BUSYBOX=out/busybox MRUBY=out/mruby LINUX=/path/to/linux \
	tools/user/build.sh out
```

The second command puts `/bin/mruby` and `/bin/mirb` into the initramfs of
the shell. The release is the one `versions.lock` names, unchanged. It is
built with floating point and `Math` (without them when `FLOAT=0`), with
32-bit integers, with a `switch` for the
interpreter's dispatch, and with a few gems (`mruby_config.rb`): the
compiler, `mruby`, `mirb`, `puts`, and the extensions of `String`, `Array`,
`Hash`, `Range`, `Integer` and `Enumerable`. The same build also makes
`out/mruby/build/host/bin/mruby`, whose output the one inside is compared
with. It needs `rake` and Ruby.

## A program of your own

```sh
clang --target=wasm32-unknown-unknown -Xclang -mlong-double-64 -fmath-errno -O2 \
	-nostdinc -isystem out/musl/include -c -emit-llvm program.c -o program.o
tools/user/link.py -o program --libc out/musl/lib program.o
```

Programs are compiled with `-Xclang -mlong-double-64`, like the C library
(`musl.sh`): the translator computes with `float` and `double`, and the 128
bits that wasm32 gives a `long double` would stop a `printf` of a fraction.
And with `-fmath-errno`: clang then calls the C library's `pow`, `sin` and the
rest, instead of writing LLVM intrinsics that only a processor or a host
library computes.

What does not work yet: threads, memory
shared between processes. A `main` that takes `envp` as a third parameter is not
called correctly; use `environ`.
