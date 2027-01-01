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
| `run.sh` | Build a kernel with the `net` features, boot it three times, then boot it with the sampler |
| `sampled.st` | The boot with a sampler: which C functions run, and how often the VM compacts its machine code |
| `report.py` | The logs as a table |

## Results, 2027-01-01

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
  times with 64 KB; on x86-64 it is not. Why is not known.
