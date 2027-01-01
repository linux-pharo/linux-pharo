#!/usr/bin/env python3
"""Put a kernel that is loaded at 1 MiB behind the boot sector and the setup code.

    tools/tinycc/bzimage.py BOOTSECT SETUP KERNEL OUT

What arch/i386/boot/tools/build.c of Linux 2.4 does, for the one case needed here.
"""
import pathlib
import struct
import sys

SECTOR = 512


def main():
    boot, setup, kernel = (pathlib.Path(name).read_bytes() for name in sys.argv[1:4])
    boot = bytearray(boot)
    sectors = max(4, -(-len(setup) // SECTOR))
    boot[497] = sectors
    struct.pack_into('<H', boot, 500, (len(kernel) + 15) // 16 & 0xffff)
    struct.pack_into('<H', boot, 508, 0)
    pathlib.Path(sys.argv[4]).write_bytes(bytes(boot) + setup.ljust(sectors * SECTOR, b'\0') + kernel)


if __name__ == '__main__':
    main()
