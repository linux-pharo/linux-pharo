# 0032 Directories of the host over 9P, and only those that were named

- Date: 2027-01-02
- Status: Proposed; built
- Decided by: not decided; proposed while building `docker run -v`

## Context

`docker run -v DIRECTORY:PLACE` gives a container a directory of the host:
what either side writes, the other sees. A guest here has no disk and no
device to reach one by.

## Decision

**The kernel of the guest mounts it over 9P** (`9P2000.L`, `fs/9p` of
mainline), and the image answers (`LPFileServer`). The bytes go over two
pipes to the agent, which carries them over the console as it carries the
input and output of any program. `arch/pharo` does not change.

Not taken: a copy of the directory into the initramfs at the start. It is
less work, and nothing that is written would come back. Not taken: virtio-fs
or a driver of our own, which would be faster and need a transport first.

**The server only shares what it was told to** (`volumeRoots:`,
`LINUX_PHARO_VOLUMES`), by default nothing. The server of the Docker API asks
for no password. Before, whoever could connect to it could start guests; with
any directory to be had, they could read and write the files of its user.
The same for `--device /dev/kvm` (`LINUX_PHARO_KVM=1`).

**A name is opened without following it** (`O_PATH | O_NOFOLLOW`), one at a
time. So a symbolic link that a guest makes is followed by the guest, among
its own files, and nothing outside of the directory can be reached.

## Consequences

- The kernel of the machines has the core of the network and 9P, 0.9 MB of
  bitcode more.
- The guest caches what it reads and writes through (`cache=mmap`, `sync`).
  Without its page cache, 9P wants the pages of a program's memory, and here
  they are not in the kernel's ([0025](0025-a-memory-of-its-own-for-every-process.md)).
  A file opened with `O_DIRECT` or `O_DSYNC` gets `EFAULT`.
- Files belong to the user of the image, whatever the guest asks for.
