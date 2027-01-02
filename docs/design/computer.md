# One computer

The Linux in the image is meant to be used like a computer: switch it on, it
starts from its disk, log in, what you write stays, restart it, and its parts
are there without being asked for. Containers are something that runs on such
a computer. This page lists the parts: what is there, what a real computer
shows in its place, and what is missing.

The image holds the parts in an `LPComputer`: disks, network card, console.
Each start of the kernel is a new `LPKernelMachine`, whose memory and tasks
are gone after a restart. What the next kernel finds is what the last one
wrote to a disk.

## The parts

"Which kernel" says whether the part is in every kernel for this machine, or
only with an option, because it costs more than five percent of a start or of
the kernel's size.

| Part | Here | On a real computer | Which kernel | Still to do |
|---|---|---|---|---|
| Processor | `/proc/cpuinfo` says "Pharo virtual machine", one processor; `uname -m` says `pharo` | Name, features, speed | Every one | More lines, and `/sys/devices/system/cpu` |
| Virtualization (`/dev/kvm`) | There when the computer that Pharo runs on has one and lets you open it; otherwise nothing is there and nothing is said ([kvm.md](kvm.md)) | The same, if the processor can do it | Every one | Pharo's minimal image cannot: it has no FFI. arm64 is not tried |
| `/dev` | Filled by the kernel (`devtmpfs`) with the devices that are there | The same, and `udev` | Every one | |
| Memory | 64 MiB unless `LINUX_PHARO_MEMORY` says otherwise; no MMU | More, with an MMU | Every one | |
| Console | One terminal on Pharo's standard input and output | A serial port, or a screen and a keyboard | Every one | |
| Disk | Not there. An ext4 in memory works, and is gone at the end | `/dev/sda`, `/dev/nvme0n1` | Option `disk` | A file of the host as a disk, and a start from it |
| Restart, switching off | `reboot` ends Pharo, like `poweroff` | Starts again; switches off | Every one | A restart with the same disk |
| Clock | Counts from the start; the date is 1970 | A battery keeps the date | Every one | The host's date at the start, and `/dev/rtc0` |
| Network card | `eth0` when somebody puts one into the machine ([network.md](network.md)) | There, with a cable or without | Option | One from the start, an address, a way out |
| What the computer is called | Nothing | DMI or a device tree: maker, model, serial number | | `/sys` has to say that this is the Pharo VM and no other machine |
| First programs | Test programs, or a shell, from an archive in memory | A distribution on the disk, its services, `login:` | | The same, from the disk |

## Options and what they cost

The rule for the kernel that everything here starts with: a part comes in
when the start and the size stay within 1.05 times of what they were.
Otherwise it is an option, and the computer as a whole uses the kernel with
the options in it. Numbers are in
[measurements](../measurements.md#a-computer-with-its-parts).
