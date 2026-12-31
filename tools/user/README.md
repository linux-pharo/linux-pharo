# User programs

Programs for the Linux that runs in the image, and what builds and tries
them. What a program and the kernel agree on is in
[docs/design/user-space.md](../../docs/design/user-space.md).

An executable for this machine is LLVM bitcode with a function `_start`:
the image translates it when the kernel starts it. Nothing is linked into
machine code, so "linking" is joining bitcode files.

| File | What it is |
|---|---|
| `init.c` | The smallest `/init`: no C library, three system calls. Prints its arguments and its environment, then becomes `/hello` when there is one |
| `hello.c` | The first program with a C library: one `printf` with conversions |
| `build.sh` | Compiles them, and packs them into an initramfs: one as `/init`, and `hello` as `/hello` next to the small init |
| `musl.sh` | Builds the C library, musl with its port to this machine, as bitcode |
| `link.py` | Joins a program's bitcode files with `crt1.o` and the members of `libc.a` it needs, and drops what nothing reaches |
| `run.sh`, `run.st` | Run a program without a kernel, on a stand-in that answers a few system calls (`LPFakeKernel`) |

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

## Under the kernel

`build.sh` writes `out/initramfs.cpio` when `LINUX` names a kernel tree:
the small init as `/init` and, when `MUSL` is set, the C program as
`/hello`, which the small init starts when it is done. `INIT=hello` makes
the C program the `/init` itself. The top-level `build.sh` does all of this
for the versions in `versions.lock`. The boot scripts take the
archive as `INITRD` ([tools/boot](../boot)).

```sh
MUSL=out/musl LINUX=/path/to/linux tools/user/build.sh out
INITRD=out/initramfs.cpio LLVM2PHARO=/path/to/llvm2pharo tools/boot/boot.sh BUILD console=pharo
```

## A program of your own

```sh
clang --target=wasm32-unknown-unknown -O2 -nostdinc -isystem out/musl/include \
	-c -emit-llvm program.c -o program.o
tools/user/link.py -o program --libc out/musl/lib program.o
```

What does not work yet: floating point (a program stops where it would
compute with one; `printf` of integers and strings is fine), `setjmp`,
threads, `fork`. A `main` that takes `envp` as a third parameter is not
called correctly; use `environ`.
