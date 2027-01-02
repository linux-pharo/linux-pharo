# One computer

The Linux in the image is meant to be used like a computer: switch it on, it
starts from its disk, log in, what you write stays, restart it, and its parts
are there without being asked for. Containers are something that runs on such
a computer.

```sh
./build.sh fetch
tools/computer/power-on.sh
```

The first time this builds the kernel and the system and installs the system
on a disk, a file. Then, and every time after that, it switches the computer
on, which ends at `login:` (root, without a password). `reboot` starts it
again with the same disk, `poweroff` ends Pharo.

The image holds the parts in an `LPComputer`: disks, network card, console.
Each start of the kernel is a new `LPKernelMachine`, whose memory and tasks
are gone after a restart. What the next kernel finds is what the last one
wrote to a disk.

## The parts

| Part | Here | On a real computer | Missing |
|---|---|---|---|
| Processor | `/proc/cpuinfo` says "Pharo virtual machine", its version, and what it runs on; `uname -m` says `pharo`. One processor | Name, features, speed | More than one |
| Virtualization | `/dev/kvm`, when the computer that Pharo runs on has one that you may open; otherwise nothing is there and nothing is said ([kvm.md](kvm.md)) | The same, if the processor can do it | Tried on x86_64 only |
| Memory | 64 MiB unless `LINUX_PHARO_MEMORY` says otherwise when the image is made; no MMU | More, with an MMU | |
| Disk | `/dev/pda`, `/dev/pdb`, and so on: files of the host, byte for byte | `/dev/sda`, `/dev/nvme0n1` | Discarding blocks; a host that is slow holds up the image |
| Network card | `eth0`. Its cable leads to a gateway and through that to the Internet, without root ([network.md](network.md#out-to-the-internet-and-in)); `FORWARD=8080:80` leads in | There, with a cable or without | DHCP: the address is in `/etc/network`. Clients filter packets with a small program, and the function that runs those [cannot be translated](kernel-features.md#two-instructions) |
| Console | One terminal, `/dev/ttyPharo0`, on Pharo's standard input and output | A serial port, or a screen and a keyboard | The size of the window |
| Clock | The kernel starts with the host's date; `/dev/rtc0` reads it | A battery keeps the date | It cannot be set |
| Restart, switching off | `reboot`, `poweroff`, `halt` | The same; after `halt` a PC stays on | |
| What it is called | `/sys/devices/soc0`: machine "Pharo virtual machine", and the version of the VM | DMI or a device tree: maker, model, serial number | |
| `/dev` | Filled by the kernel (`devtmpfs`) with the devices that are there | The same, and `udev` | |
| System | musl, busybox, an init with scripts, on ext4 | A distribution | Packages |

`/dev/kvm`, `/dev`, the restart and the date are in every kernel for this
machine. The disk, the network, `/sys` and users cost more than a few percent
of its size, so they are in the kernel of the computer
([computer.config](../../experiments/kernel-features/fragments/computer.config))
and not in that of the quick checks. Numbers are in
[measurements](../measurements.md#a-computer-with-its-parts).

## The disk

[disk.c](https://github.com/linux-pharo/linux/blob/pharo-7.4/arch/pharo/kernel/disk.c)
is a small synchronous driver: the kernel asks the image to read, write or
flush, and the request is done when the image answers. Linux's own
`virtio-blk` would have needed a transport of our own, because there is no
memory-mapped I/O here, and a queue that the image reads out of the kernel's
memory; what it gives, several requests at once, one process that reads and
writes a file cannot use.

What was written is not safe before a flush. The driver says that there is a
write cache, ext4 asks for flushes where the order matters to it, and a flush
is the host's `fsync`. `checks/disk` records every write and every flush of a
program that writes, makes the disk again as it may look when the power fails
at one of many moments (all that was flushed, and any part of the rest in any
order), and lets `e2fsck` repair it: what was flushed has to be there.

Two kernels on one file system destroy it, so the scripts lock the file.
