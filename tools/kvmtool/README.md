# Docker in a virtual machine of the Linux in the image

```
this computer (x86_64, with /dev/kvm)
  Pharo
    Linux for the machine in the image          no instruction of x86
      kvmtool, unchanged C                      a program of that Linux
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
| `serve.sh` | Serves the docker command from Pharo with one image more, `x86`, in which `docker` is Docker's own |
| `docker.c`, `frames.h`, `guest/agent.c` | That `docker`: a program of the Linux in the image, and what does its requests in the other |
| `count.sh` | Counts what kvmtool asked of KVM, from a log of `strace` |

## docker run in docker run

```sh
tools/kvmtool/serve.sh KVMTOOL GUEST &
DOCKER_HOST=tcp://127.0.0.1:2375 docker run --device /dev/kvm -it x86 sh
/ # docker run -it --rm alpine sh
```

The outer `docker run` is answered by Pharo: its container is a Linux for the
machine in the image. The inner one is answered by Docker's own `dockerd`,
which cannot run there, as it is a program for x86_64. So `docker` is a small
program that starts the other Linux when it is first called, and hands on its
arguments, standard input, signals and the size of the terminal. What is
written to standard output and to standard error comes back apart, and the
status is that of Docker's `docker`.

- The other Linux shows the files of the first one in `/host`, by 9P. `-v
  /a:/b` and `-v ./a:/b` mean directories of the caller; `docker` starts in the
  directory of the caller. An absolute path in another option is one of the
  other Linux: write `/host` in front.
- It gets 512 MiB and one processor, keeps its images and containers in
  memory, and ends with the container around it, or by `docker x86 stop`.
- The image has 120 MB, which every container holds, so each machine of
  Pharo's server gets 512 MiB more than usual.

`.github/workflows/docker-inside.yml` does all of it. How `/dev/kvm` works
inside: [docs/design/kvm.md](../../docs/design/kvm.md).
