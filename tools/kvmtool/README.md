# Docker in a virtual machine of the Linux in the image

```
this computer (x86_64, with /dev/kvm)
  Pharo
    Linux for the machine in the image          no instruction of x86
      kvmtool, in C                             a program of that Linux
        Alpine Linux for x86_64, its own kernel on the real processor
          dockerd, containerd, runc             Docker's own static programs
            docker run hello-world
```

| File | |
|---|---|
| `versions.lock` | What is used: kvmtool, Alpine, Docker |
| `build.sh` | Builds kvmtool for this computer and, as bitcode, for the image; `port/` holds what stands in for instructions of x86 |
| `guest.sh`, `guest/` | Make the guest: kernel, first file system, disk. Runs downloaded programs as root in a chroot |
| `guest-command.txt` | kvmtool's arguments, the same inside and outside |
| `start.sh` | Starts the guest without Pharo, to compare |
| `run.sh`, `init.c`, `gateway.st` | Start it from the Linux in the image, with `NETWORK=1` also with a way to the Internet |
| `uip-use-after-free.diff` | The one change of kvmtool: a mistake that musl shows, outside of the image too |
| `count.sh` | Counts what kvmtool asked of KVM, from a log of `strace` |

`.github/workflows/docker-inside.yml` does all of it. How `/dev/kvm` works
inside: [docs/design/kvm.md](../../docs/design/kvm.md).
