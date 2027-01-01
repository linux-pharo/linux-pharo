# A kernel compiled inside

The Linux that runs in a Pharo image compiles another Linux: TinyCC 0.9.27,
unchanged, runs there as an ordinary program and makes an i386 kernel of the
sources of Linux 2.4.26, 257 files in one command. The result is the same,
byte for byte, as what the same TinyCC makes on the computer itself, and it
starts on an emulated PC.

```sh
./build.sh fetch && ./build.sh build     # the kernel that runs in Pharo
tools/tinycc/build.sh                    # everything else
```

The last lines, from a run on x86_64:

```text
build: /bin/tcc ended with 0 after 30174 ms, 0 ms in the program and 30170 ms in the kernel
the same: hello.elf, 1152 bytes
the same: sched.o, 18448 bytes
the same: tccpp.o, 66496 bytes
the same: tccelf.o, 43624 bytes
the same: i386-asm.o, 23612 bytes
the same: kernel.bin, 2083431 bytes
Linux version 2.4.26 (linux@pharo) (TinyCC 0.9.27, in a Pharo image) #1 Fri Jan 1 00:00:00 UTC 2027
...
2 3 5 7 11 13 17 19 23 29 31 37 41 43 47
compiled by TinyCC inside a Pharo image
```

It is a demonstration and a test. The compiler reads 194 MB of source,
counting a header every time it is included, and one wrong answer of one
function would show in the output. How long it takes is the number to watch
when something is made faster
([measurements](../../docs/measurements.md#a-kernel-compiled-inside)).

| File | What it is |
|---|---|
| `build.sh` | Fetches, builds, boots, compares, starts the result; what each step does is at its top |
| `versions.lock` | The four things it fetches, with their checksums |
| `commands` | What the machine does: a compiler call or a file to hand out on each line |
| `init.c` | The `/init` that runs `commands` and prints files as text |
| `receive.py` | Turns that text back into files |
| `hello.c` | The first program compiled there, and the first one the new kernel runs |
| `strtod.c` | `strtod` with integers only, in place of the C library's |
| `linux-2.4.26.patch` | What TinyCC 0.9.27 needs changed in the kernel beyond TCCBOOT's patch |
| `tree.py` | Puts together the 1,309 files of the kernel that are needed |
| `bzimage.py`, `romfs.py` | Make of the kernel and of `hello` what a PC starts |

## Where the parts are from

Nothing of them is in this repository; `build.sh` fetches them.

- [TinyCC](https://bellard.org/tcc/) 0.9.27, LGPL-2.1. Nothing in it is
  changed. It compiles, assembles and links in one process, so it needs no
  `fork`. The current development version refuses this kernel: it does not
  take an array of an incomplete type, which old versions of gcc did.
- [Linux 2.4.26](https://cdn.kernel.org/pub/linux/kernel/v2.4/), GPL-2.0.
- [TCCBOOT](https://bellard.org/tcc/tccboot.html) by Fabrice Bellard, 2004,
  GPL: a boot loader that compiled this kernel with TinyCC 0.9.21 and
  started it. Its patch and its configuration of the kernel are used, and
  from its CD image the list of the files and eight files that the source
  does not have. [`linux-2.4.26.patch`](linux-2.4.26.patch) is ours and comes on top.

Linux 2.4.26 is from 2004. TinyCC does not compile a current kernel.

## Limits

- The compiler reads numbers with a fraction and writes their bits; it
  cannot compute with them here (`1.5 * 2` in a source stops it), and a
  `long double` ends it with a message.
- The option `-bench` prints numbers with a fraction and stops it as well.
- All the time is counted as time in the kernel: the machine does not tell
  the kernel yet when the program runs.
- 22 KB of the 64 KB of a program's stack are used. Nothing notices when a
  program uses more than there is.
