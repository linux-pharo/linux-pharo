#!/usr/bin/env python3
"""A root file system for the i386 kernel: a romfs with /sbin/init and a console.

    tools/tinycc/romfs.py INIT OUT

INIT is a static program for i386. OUT is what the kernel takes as its initial RAM disk.
The format is in the kernel's Documentation/filesystems/romfs.txt.
"""
import pathlib
import struct
import sys

DIRECTORY, FILE, CHARACTER, EXECUTABLE = 1, 2, 5, 8


def padded(data):
    return data + b'\0' * (-len(data) % 16)


def checked(data, at, covered):
    """data with the word at `at` set so that the big-endian words of the first `covered` bytes sum to 0"""
    total = sum(struct.unpack(f'>{covered // 4}I', data[:covered]))
    return data[:at] + struct.pack('>I', -total & 0xffffffff) + data[at + 4:]


def entry(offset, last, kind, name, special=0, content=b''):
    """One file header with its content, to be put at `offset`."""
    head = padded(name.encode() + b'\0')
    size = 16 + len(head) + len(padded(content))
    following = 0 if last else offset + size
    header = struct.pack('>4I', following | kind, special, len(content), 0) + head
    return checked(header, 12, len(header)) + padded(content)


def main():
    init = pathlib.Path(sys.argv[1]).read_bytes()
    start = 16 + len(padded(b'root\0'))
    image, at = b'', start
    # "/", whose first entry is the next header; then the directories, each before its one file.
    for last, kind, name, special, content in (
            (True, DIRECTORY | EXECUTABLE, '.', 1, b''),
            (False, DIRECTORY | EXECUTABLE, 'dev', 2, b''),
            (True, DIRECTORY | EXECUTABLE, 'sbin', 1, b''),
            (True, CHARACTER, 'console', 5 << 16 | 1, b''),
            (True, FILE | EXECUTABLE, 'init', 0, init)):
        image += entry(start + len(image), last, kind, name, 0, content)
    # The directories name the offset of their first entry, known only now: "/" the second
    # header, /dev the fourth, /sbin the fifth.
    offsets = [start + 32 * n for n in range(5)]
    parts = [bytearray(image[32 * n:32 * n + 32]) for n in range(5)]
    for number, special in ((0, offsets[1]), (1, offsets[3]), (2, offsets[4]), (3, 5 << 16 | 1)):
        struct.pack_into('>2I', parts[number], 4, special, 0)
        struct.pack_into('>I', parts[number], 12, 0)
        parts[number] = bytearray(checked(bytes(parts[number]), 12, 32))
    image = b''.join(map(bytes, parts)) + image[160:]
    full = start + len(image)
    whole = b'-rom1fs-' + struct.pack('>2I', full, 0) + padded(b'root\0') + image
    whole = checked(whole, 12, min(512, len(whole)))
    pathlib.Path(sys.argv[2]).write_bytes(whole + b'\0' * (-len(whole) % 1024))


if __name__ == '__main__':
    main()
