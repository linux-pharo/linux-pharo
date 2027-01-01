# How fast sockets are inside this machine

Two ends of a connection, both inside the kernel that runs in the image:
TCP over the loopback device, an AF_UNIX stream and a pipe.

```sh
./build.sh fetch          # the kernel, llvm2pharo, musl and the VM, in work/
LLVM2PHARO=work/llvm2pharo MUSL=work/musl-pharo PHARO_VM=work/vm/pharo \
    experiments/network/run.sh work/linux work/network
```

| File | What it is |
|---|---|
| `speed.c` | The program that measures, in the place of `/tests`. It also compiles for the host |
| `run.sh` | Build a kernel with the `net` features, boot it three times, then boot it with the sampler; for several sizes of the VM's room for machine code if asked |
| `sampled.st` | The boot with a sampler: which C functions run, and how often the VM compacts its machine code |
| `report.py` | The logs as a table |
| `debug.st` | The questions of [skills/debugging](../../skills/debugging/SKILL.md), asked of TCP |
| `between.sh`, `between.c`, `between.st` | TCP between two machines of one image, next to the loopback device of one |
| `table.st` | What a frame costs in the switch between them |

The results of the last two are in
[docs/design/network.md](../../docs/design/network.md#what-it-costs); the
rest of this page is about the first five.

## Results, 2027-01-01, with 1.25 MB for machine code

Rented machines with 4 cores, x86-64 and aarch64 (Neoverse-V2), nothing
else running on them. Kernel `00b4595db`, llvm2pharo `0cff7ad`, VM release
`linux-pharo-20270101-884efbe`, 128 MiB. Middle of three boots, two seconds
each after one second of warm-up. MB is 1,000,000 bytes. "One" is a single
process with both ends, "two" a writer and a reader that block.

| | x86-64, one | x86-64, two | aarch64, one | aarch64, two |
|---|---|---|---|---|
| TCP, 1 KB at a time, MB/s | 3.2 | 3.8 | 6.9 | 9.4 (4.7 to 9.5) |
| TCP, 16 KB | 26.9 | 29.1 | 36.1 | 14.4 |
| TCP, 64 KB | 38.7 | 40.1 | 39.8 | 15.4 |
| AF_UNIX, 64 KB | 52.8 | 51.7 | 51.2 | 50.7 |
| Pipe, 64 KB | 52.1 | 48.6 | 50.3 | 48.6 |
| TCP, frames of 1,500 bytes, not joined (TSO and GSO off) | 18.4 | 18.1 | 16.0 | 6.4 |
| One byte there and back, TCP, median / 90% | | 381 / 470 us | | 156 / 187 us |
| The same, AF_UNIX | | 109 / 134 us | | 52 / 54 us |
| The same, pipe | | 29 / 35 us | | 17 / 18 us |

- The kernel's clock agrees with the host's within 0.5%.
- No checksum of the data is computed: the loopback device says that it does
  it, and the sampler finds only the checksums of headers, each in at most
  1.2% of the samples.
- With 64 KB at a time on x86-64, 70% of the time is `memcpy`, which is a
  loop of C here. A kernel and a C library that leave `memcpy` to the image
  carry 149 MB/s (x86-64) and 31 MB/s (aarch64) between two processes, and
  162 and 180 MB/s within one.
- With small pieces there is no single place: the time is spread over the
  functions of TCP and IP.
- On aarch64, TCP between two processes is slower than within one, by 2.5
  times with 64 KB; on x86-64 it is not. The next section says why.

## Why two processes were slower on aarch64

The VM keeps the JIT's machine code in a place of fixed size, 1.25 MB unless
told otherwise. What TCP needs with two processes did not fit on aarch64. The
VM threw code away to make room and had to make it again a moment later. With
`e11cb48`, `boot.sh` asked for 8 MB; now it asks for 16 MB.

`a398577`, which has that change, `memcpy` in the image and a newer
translator. Both sizes on the same machine, taking turns, three boots each,
middle in MB/s:

```sh
CODE_SIZES='1280k 8m' SPEED_ONLY=tcp- SAMPLED='tcp-two-65536 tcp-one-65536' ...
```

| TCP | aarch64, 1.25 MB | aarch64, 8 MB | x86-64, 1.25 MB | x86-64, 8 MB |
|---|---|---|---|---|
| One process, 1 KB | 4.4 | 4.5 | 3.5 | 3.6 |
| One process, 16 KB | 65.4 | 67.6 | 50.0 | 53.5 |
| One process, 64 KB | 107.1 | 161.6 | 124.8 | 124.5 |
| Two processes, 1 KB | 3.1 | 5.3 | 3.7 | 4.1 |
| Two processes, 16 KB | 25.1 | 123.0 | 37.9 | 63.3 |
| Two processes, 64 KB | 22.5 | 154.5 | 61.1 | 127.9 |
| Two processes, frames of 1,500 bytes | 7.0 | 37.6 | 23.8 | 28.2 |
| Two processes, one byte there and back, median | 308 us | 313 us | 398 us | 405 us |
| Times the VM made room in 8 s, two processes, 64 KB | 1,815 | 1 | 916 | 0 |
| The same, one process | 857 | 0 | 27 | 0 |

The slow case slept less and sent larger segments (159 sleeps of the reader
against 5,936, 50,395 bytes in a segment against 34,526), so neither task
switches nor small packets were the reason. Checksums were not either: no
checksum of data is computed, and a kernel that counted its calls saw none of
`__skb_checksum_complete`.
