# The network between machines

Several Linux machines run in one Pharo image, and a switch in the image
joins them. Each has an Ethernet device, `eth0`. The switch is a project of
its own, [mininet-pharo](https://github.com/linux-pharo/mininet-pharo): it
needs no kernel, and any Pharo image can load it. This page says how to use
it, how it is built, what it costs, and what is not there yet.

Everything here was run on 2027-01-01, except where it says so.

## Try it

```sh
./build.sh fetch
tools/network/pair.sh
```

[pair.sh](../../tools/network/pair.sh) builds a kernel with networking and a
busybox with `ping` and `nc`, and starts two machines in one image: `alpha`
with the address 10.0.0.1 and `beta` with 10.0.0.2. Each pings the other,
`alpha` sends `beta` a megabyte of random bytes with `nc`, and both print
its hash. At the end comes the table of the switch:

```
alpha| ping -c 4 10.0.0.2
alpha| PING 10.0.0.2 (10.0.0.2): 56 data bytes
alpha| 64 bytes from 10.0.0.2: seq=0 ttl=64 time=11.344 ms
alpha| 64 bytes from 10.0.0.2: seq=1 ttl=64 time=3.758 ms
alpha| 64 bytes from 10.0.0.2: seq=2 ttl=64 time=1.511 ms
alpha| 64 bytes from 10.0.0.2: seq=3 ttl=64 time=0.758 ms
alpha| 
alpha| --- 10.0.0.2 ping statistics ---
alpha| 4 packets transmitted, 4 packets received, 0% packet loss
alpha| round-trip min/avg/max = 0.758/4.342/11.344 ms
...
0 any -> as an ordinary switch: 1645 frames, 1157574 bytes
learned: 02:00:00:00:00:01 at port alpha, 624 frames, 41388 bytes
learned: 02:00:00:00:00:02 at port beta, 1020 frames, 1116144 bytes
not learned: to all other ports, 1 frames, 42 bytes
port alpha (number 1): in 1021 frames, 1116186 bytes; out 624 frames, 41388 bytes; dropped 0
port beta (number 2): in 624 frames, 41388 bytes; out 1021 frames, 1116186 bytes; dropped 0
```

A script of your own goes in the place of
[ping.st](../../tools/network/ping.st): `tools/network/pair.sh SCRIPT.st`.
It gets the switch and the machines, and blocks to type a command on a
machine's console and to wait for its prompt
([pair.st](../../tools/network/pair.st) lists them).

### Three machines, two switches

[pingall.sh](../../tools/network/pingall.sh) starts three machines with the
network that mininet-pharo describes in a few lines. Only the second line is
about Linux:

```smalltalk
net := VNNetwork new.
net hostMaker: [ :name :number | LPNetworkHost start: LPKernel name: name number: number initrd: LPInitrd ].
#( s1 s2 ) do: [ :name | net addSwitch: name ].
#( h1 h2 h3 ) do: [ :name | net addHost: name ].
net link: #h1 to: #s1; link: #h2 to: #s1; link: #h3 to: #s2.
(net link: #s1 to: #s2) delay: 10.
net pingAll
```

```
ms            h1      h2      h3
h1             -    0.88   37.63
h2          1.00       -   27.33
h3         24.37   23.12       -
0 of 6 lost
```

The times are those that the `ping` of each machine shows. The cable between
the switches holds each frame for 10 ms, in each direction.
`LPNetworkHost`, in the package `LinuxPharo-Network`, is a machine as such a
host: it types on the console and reads what appears.

### A Linux in QEMU on the same switch

[qemu.sh](../../tools/network/qemu.sh) boots one machine in the image and one
in QEMU, and joins them by a switch in the image. The cable to QEMU is UDP at
127.0.0.1, one frame in each datagram; nothing needs root:

```
ping -c 4 10.0.0.2
PING 10.0.0.2 (10.0.0.2): 56 data bytes
64 bytes from 10.0.0.2: seq=0 ttl=64 time=4.768 ms
64 bytes from 10.0.0.2: seq=1 ttl=64 time=17.808 ms
64 bytes from 10.0.0.2: seq=2 ttl=64 time=57.123 ms
64 bytes from 10.0.0.2: seq=3 ttl=64 time=14.974 ms

--- 10.0.0.2 ping statistics ---
4 packets transmitted, 4 packets received, 0% packet loss
round-trip min/avg/max = 4.768/23.668/57.123 ms
```

Then a megabyte goes there and back with `nc`, and the hashes are compared.
What leaves the image gets its checksums finished and is cut to what an
Ethernet carries. That part, and the description of the network as a project
in a file, is [gns3-pharo](https://github.com/linux-pharo/gns3-pharo);
`LPNetworkNode` is a machine as one of its nodes. With `UBRIDGE=` and the path
of uBridge, the program that GNS3 uses for links, that stands in between.

A switch of mininet-pharo whose rules are a P4 program is
[p4-pharo](https://github.com/linux-pharo/p4-pharo): the program becomes a
Pharo class that can be changed while packets go through. `build.sh` does not
fetch it, and it was not tried with the machines of this page.

### In gns3-gui, the window of GNS3

[gns3.sh](../../tools/network/gns3.sh) serves the projects of an image to
`gns3-gui` (2.2 and 3.x), over the HTTP API that `gns3-server` speaks
([gns3-pharo](https://github.com/linux-pharo/gns3-pharo/blob/main/docs/gns3.md)),
with a node type `linux`: a machine of the hypervisor (`LPGuestNode`, package
`LinuxPharo-GNS3`). In the window one places `linux` nodes and an Ethernet
switch, draws the links, starts them, and double-clicks a node: its console
opens in a telnet window.

```sh
./build.sh fetch
tools/network/gns3.sh      # prints the port, the user and a password
```

On the consoles of two of them, `linux-1` and `linux-2`:

```
/ # ip addr add 192.168.5.1/24 dev eth0          (on linux-2: 192.168.5.2/24)
/ # ping -c 3 192.168.5.2
```

Each machine boots with the address that gns3-pharo gave its node, `10.0.0.1`
for the first, on `eth0` with the network `10.0.0.0/16`, so a *Pharo host* on
the same switch answers it too. Stop is a power cut and start boots a new
machine: what was set in it is gone, and an open telnet window goes on with the
new boot. Control-C works, as the shell of [gns3-init](../../tools/network/gns3-init)
has the console as its terminal. Delete and close end the machines. The shell
is busybox `hush` without line editing: the arrow keys and Tab do not work, and
the prompt does not say the name of the machine (`uname -n` does, and so does
the title of the terminal).

### Out to the Internet, and in

[gateway.sh](../../tools/network/gateway.sh) starts one machine behind
`VGGateway`, the gateway of mininet-pharo: a router that translates addresses,
written in Pharo over ordinary sockets. Nothing needs root. The machine
fetches a file of 1.2 MB from the Internet with busybox `wget`, whose hash has
to be the one that the computer gets, and then serves a page with busybox
`httpd` to `curl` on the computer, through a forwarded port:

```
alpha# wget -q -T 30 -O /tmp/page http://archive.debian.org/debian/pool/main/s/sed/sed_4.4.orig.tar.xz && sha256sum /tmp/page
cbd6ebc5aaf080ed60d0162d7f6aeae58211a1ee9ba9bb25623daa6cd942683b  /tmp/page
alpha# wget -q -T 5 -O /tmp/page http://169.254.169.254/; echo status $?
wget: can't connect to remote host (169.254.169.254): Connection refused
...
gateway: curl got: hello from Linux in Pharo
```

The machine has the addresses of QEMU's user networking: `ip=` gives it
10.0.2.15 with the default route 10.0.2.2, and `/etc/resolv.conf` names
10.0.2.3. By default it reaches the public Internet only: not the computer it
runs on, not private networks, not the metadata service of a cloud. What the
gateway does and does not do is in the README of mininet-pharo.

Run on 2027-01-02 on an aarch64 computer with 2 cores that other work was
using, with the kernel at 687f044b0, once: between the machine and a server on
the same computer, 9 to 15 MB/s towards the machine and 6 to 12 MB/s from
its `httpd`, with frames of 1,500 or 65,520 bytes.

## Joining machines

```smalltalk
switch := VSSwitch new.
#( 1 2 ) do: [ :index |
	device := LPNetworkDevice hardwareAddress: #[ 2 0 0 0 0 ] , (ByteArray with: index).
	machine := kernelClass new.
	machine
		networkDevice: device;
		commandLine: 'console=pharo ip=10.0.0.' , index printString , ':::255.255.255.0:::off'.
	switch connect: device named: index.
	machine start: 'start_kernel' withArguments: #(  ) ]
```

- Set the device before the machine starts: the driver asks for it once. A
  machine without one has only the loopback device.
- The kernel needs `CONFIG_PHARO_NET`, and `CONFIG_IP_PNP` to understand
  `ip=` ([kernel.config](../../tools/network/kernel.config) on top of
  [net.config](../../experiments/kernel-features/fragments/net.config)).
  `ifconfig` in the machine works as well.
- `device mtu: 65520` lets a frame carry 64 KB. Inside the image nothing
  limits a frame to 1,500 bytes, and large ones are several times faster
  (below). All machines on a switch need the same value. The default is
  1,500, which every Ethernet takes.

## What the switch does with a frame

A table of rules decides. Each rule has a priority, conditions, actions and
a count of the frames and bytes it was used for. The matching rule with the
highest priority is used, and only that one. In the beginning there is one
rule, for everything that no other matches: treat the frame as an ordinary
switch does. Its action learns from each frame by which port the sender is
reached, and sends the frame by the port of its receiver, or by all others
when it has not seen him. Rules you add go before it:

```smalltalk
"Web requests to one machine are lost."
switch addRule: ((VSRule priority: 100)
	where: #destinationAddress is: (VSPacket internetAddress: '10.0.0.2');
	where: #protocol is: 6;
	where: #destinationPort is: 80;
	yourself).

"Everything to beta arrives 50 ms later."
switch addRule: ((VSRule priority: 100)
	where: #destination is: (VSPacket hardwareAddress: '02:00:00:00:00:02');
	do: (VSDelay milliseconds: 50 then: { VSOutput to: beta })).

"Pull beta's cable, and put it back."
beta down.
beta up.

switch printTableOn: Stdio stdout
```

`beta` is the port that `connect:named:` answered.

| | |
|---|---|
| Conditions | `inPort`, `source`, `destination`, `etherType`, `protocol`, `sourceAddress`, `destinationAddress`, `sourcePort`, `destinationPort`: the selectors of `VSPacket`. Compared as they are, or through a mask |
| Actions | `VSLearn` (as an ordinary switch), `VSOutput` (one port), `VSFlood` (all others), and before them `VSDelay`, `VSLoss` and `VSLimit` (later, not all, not too fast). None: the frame is dropped |

All of it was tried between two machines: with the second rule, `ping`
showed 52.7 to 56.6 ms in place of about 2; with the first, `nc` to port 80
got no answer while port 81 refused at once; with the cable pulled nothing
came back, and afterwards it went on.

## How it is built

```
 machine alpha                                         machine beta
 arch/pharo/kernel/net.c                               net.c
   | pharo_host_net_write          pharo_host_net_read ^  ^ interrupt 2
   v                                                   |  |
 LPNetworkDevice --receive:--> VSPort  VSSwitch  VSPort --deliver:--> LPNetworkDevice
```

**In the kernel**, `arch/pharo/kernel/net.c` is a driver of under 200 lines.
It asks the image for three things, declared in `asm/host.h`:

| Function | |
|---|---|
| `pharo_host_net_config(dev, config, size)` | The hardware address and the sizes of frames, once |
| `pharo_host_net_write(dev, frame, len)` | Send a frame. It answers nothing: what cannot go anywhere is lost, as on a wire |
| `pharo_host_net_read(dev, buf, size)` | Take the oldest frame that has arrived; 0 when there is none |

Interrupt 2 says that a frame has arrived. The handler takes up to 64 and
hands them to the network stack. If there may be more, it raises the
interrupt again, so that the stack gets its turn in between. There is no
virtio: its rings save exits from a virtual machine, and here the way out is
one message send.

**Nobody computes checksums** of TCP and UDP. The driver says that the
device does, and that it has verified those of what arrives: a frame is
copied inside one image, and nothing can damage it. In a frame that you look
at in the switch, the checksum is therefore not finished, and whoever takes
frames out of the image has to finish it, as gns3-pharo does.

**In the image**, `LPNetworkDevice` (package `LinuxPharo-Kernel`) is the
device. What lies behind it is two messages: it sends `receive:` with a frame
to what it is linked to, and gets `deliver:` with a frame for its kernel. It
does not know the switch, and the switch knows nothing of Linux.
Anything that answers `link:`
and `deliver:` can be on a port; the tests use a device that collects frames.

**Processes.** The switch has one process, above the machines' tasks. It
handles one frame after the other, so the table needs no lock. Devices put
frames into its ring of 1,024, and each device has a ring of 256 for its
kernel; a frame that finds no room is counted and lost, and TCP sends it
again. The machines share one processor: when one waits, the other runs.

## What it costs

### A frame in the switch

From `receive:` to `deliver:`, with no machine at either end
([table.st](../../experiments/network/table.st), middle of five rounds):

| Rules added | x86-64 | aarch64 | x86-64, four kinds | aarch64, four kinds |
|---|---|---|---|---|
| None | 1.7 us | 1.8 us | | |
| 1 | 1.9 us | 1.9 us | | |
| 10 | 2.0 us | 2.1 us | 3.1 us | 3.0 us |
| 100 | 2.0 us | 2.1 us | 2.9 us | 2.6 us |
| 1,000 | 1.3 us | 1.5 us | 2.3 us | 2.8 us |

No rule matches in these runs, so each has to be ruled out. Rules that look at
the same fields are found together in a dictionary; "four kinds" look at four
different sets of fields, which makes four searches. The
last row was measured with fewer frames, and so with less garbage.

### TCP

[between.sh](../../experiments/network/between.sh): two machines, next to
the loopback device of one machine, where both programs run on one kernel
and nothing passes the driver. 64 MiB for each machine. Rented machines
with 4 cores, of which one works. Middle of three boots, two seconds each
after one of warm-up; of nine boots for the loopback device. MB is 1,000,000
bytes.

| | x86-64 | aarch64 (Neoverse-V1) |
|---|---|---|
| Two machines, 64 KB at a time, frames of 1,500 bytes | 16.5 MB/s | 12.4 MB/s |
| The same, 9,000 bytes | 56.6 MB/s | 44.5 MB/s |
| The same, 65,520 bytes | 129.4 MB/s | 92.1 MB/s |
| Loopback, 64 KB at a time | 201 MB/s | 152 MB/s |
| Two machines, 16 KB at a time, frames of 1,500 / 9,000 / 65,520 bytes | 14.8 / 43.5 / 62.5 MB/s | 10.8 / 33.9 / 46.0 MB/s |
| Loopback, 16 KB | 136 MB/s | 102 MB/s |
| Two machines, 1 KB at a time, frames of any size | 4.6 to 4.9 MB/s | 3.6 to 3.7 MB/s |
| Loopback, 1 KB | 7.4 MB/s | 6.0 MB/s |
| Two machines, one byte there and back, median / 90% | 318 / 379 us | 415 / 473 us |
| Loopback, the same | 247 / 286 us | 314 / 358 us |

- The size of a frame decides. With 1,500 bytes, a frame takes about 90 us
  on x86-64, in both kernels together; the switch's part of that is one or
  two. With 65,520 bytes there are far fewer frames, and two machines reach
  about three fifths of what the loopback device of one does.
- The way through two kernels and the switch adds 70 to 100 us to one byte
  there and back.
- No frame was lost, in these runs and in one with TCP in both directions
  at once (1.2 GB).
- The first `ping` takes longer than the others: the JIT has not compiled
  the code on its way yet.

## Not there yet

- **DHCP at the gateway,** ping of the outside, IPv6 and forwarded UDP ports.
- **More than one device** in a machine. The functions take a number for it;
  the driver and the image know only 0.
- **DHCP and `tcpdump`.** Both use socket filters, and the translator does not
  know an instruction of the kernel's BPF interpreter
  ([kernel-features.md](kernel-features.md)).
- **Rules that change a frame.**
- **Large frames when memory is short.** The driver asks the kernel for each
  frame in one piece, 64 KB if it is that large. When there is none, the
  frame is lost and counted as `dropped` by `ifconfig`. It did not happen in
  the runs above.
