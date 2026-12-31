# Kernels with more features

How far does the kernel get when it is configured with more than
`tinyconfig`? One command answers it for any set of features: it builds
the kernel, translates all of it, boots it, asks it for the features and
writes down where it stopped. What came out is in
[docs/design/kernel-features.md](../../docs/design/kernel-features.md).

```sh
./build.sh fetch          # the kernel, llvm2pharo, musl and the VM, in work/
LLVM2PHARO=work/llvm2pharo MUSL=work/musl-pharo PHARO_VM=work/vm/pharo \
    experiments/kernel-features/run.sh work/linux work/features all
```

Instead of `all`, name one or several of the files in
[fragments](fragments) (`net`, `block sysfs`), or put them on top of each
other in one kernel (`block+sysfs`). `base` is the configuration the
project boots, `large` is the one x86-64 kernels use by default, `yes` is
`allyesconfig`. The head of [run.sh](run.sh) lists the settings. It needs
the programs `build.sh` needs, and `mke2fs`.

| File | What it is |
|---|---|
| `fragments/*.config` | The features, one file for each step |
| `yes.config` | What `allyesconfig` must leave out here |
| `run.sh` | Configure, build, translate, boot, weigh |
| `probe.c` | The program that asks: 21 questions, from `mmap` to a TCP connection over the loopback device |
| `report.py` | Reads the logs into `result.json`, and any number of those into a table |

A kernel that stops half-way is a result, not a failure of the script. The
questions are asked in order, each named before it is asked, so the last
line of `boot.log` says where it stopped; `report.py` adds the C functions
that were running.

To check that the shell still works with another configuration, let
`build.sh` boot the kernel that `run.sh` built:

```sh
ln -s features/all/build work/build
./build.sh boot
```

With a RAM disk in the kernel one expected line is worded differently
("Trying to unpack rootfs image as initramfs" for "Unpacking initramfs")
and is reported missing.
