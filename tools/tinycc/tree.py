#!/usr/bin/env python3
"""Make the directory that TinyCC compiles Linux 2.4.26 in.

    tools/tinycc/tree.py CD LINUX INCLUDE OUT

CD is the image of TCCBOOT's CD, LINUX the kernel's source with the patches applied, INCLUDE
TinyCC's own headers. OUT gets the 1,301 files of the source that the CD has, because those
are the ones this configuration reads, and from the CD itself only what the source does not
have: the configuration, four headers and sources that the kernel's build generates, and the three that
TCCBOOT adds to take the place of a linker script. OUT/kernel.args is TinyCC's command line.
"""
import pathlib
import re
import shutil
import struct
import sys
import zlib

# What the CD says about who compiled the kernel would not be true.
COMPILE_H = '''#define UTS_VERSION "#1 Fri Jan 1 00:00:00 UTC 2027"
#define LINUX_COMPILE_TIME "00:00:00"
#define LINUX_COMPILE_BY "linux"
#define LINUX_COMPILE_HOST "pharo"
#define LINUX_COMPILE_DOMAIN "localdomain"
#define LINUX_COMPILER "TinyCC 0.9.27, in a Pharo image"
'''
# TinyCC 0.9.27 calls two helpers by other names than 0.9.21 did, and in one of them the
# low half has to be shifted without its sign.
HELPERS = (('__sardi3', '__ashrdi3'), ('__shldi3', '__ashldi3'),
           ('| (u.s.low >> (32 - b))', '| ((unsigned)u.s.low >> (32 - b))'))
FLAGS = ('-nostdinc -Itcc/include -Iinclude -D__KERNEL__ -D__GNUC__=2 -D__GNUC_MINOR__=95 '
         '-D__OPTIMIZE__ -fno-common')
SOURCES = 'usr/src/linux/'


def files_of_romfs(image):
    """path -> content of the regular files of a romfs"""
    files = {}

    def name_at(offset):
        end = image.index(b'\0', offset)
        return image[offset:end].decode('latin-1'), (end + 16) & ~15

    def walk(offset, directory):
        while offset:
            following, special, size, _ = struct.unpack_from('>4I', image, offset)
            name, content = name_at(offset + 16)
            if name not in ('.', '..') and following & 7 == 1:
                walk(special, f'{directory}{name}/')
            elif following & 7 == 2:
                files[directory + name] = image[content:content + size]
            offset = following & ~15

    walk(name_at(16)[1], '')
    return files


def initrd_of(cd):
    """The compressed RAM disk is one piece of the CD, and the only gzip file on it that is a romfs."""
    at = -1
    while (at := cd.find(b'\x1f\x8b\x08', at + 1)) >= 0:
        try:
            content = zlib.decompressobj(31).decompress(cd[at:])
        except zlib.error:
            continue
        if content.startswith(b'-rom1fs-'):
            return content
    sys.exit('no romfs on the CD')


def main():
    cd, linux, include, out = map(pathlib.Path, sys.argv[1:])
    shutil.rmtree(out, ignore_errors=True)
    files = files_of_romfs(initrd_of(cd.read_bytes()))
    taken = []
    for path, content in files.items():
        if not path.startswith(SOURCES):
            continue
        path = path[len(SOURCES):]
        if '..' in path.split('/'):
            sys.exit(f'a path that leaves the directory: {path}')
        source = linux / path
        if source.exists():
            content = source.read_bytes()
        else:
            taken.append(path)
        if path == 'include/linux/compile.h':
            content = COMPILE_H.encode()
        elif path == 'tcc/dummy_syms.c':
            text = content.decode()
            for old, new in HELPERS:
                text = text.replace(old, new)
            content = text.encode()
        (out / path).parent.mkdir(parents=True, exist_ok=True)
        (out / path).write_bytes(content)
    shutil.copytree(include, out / 'tcc/include')
    sources = re.findall(rf'^{SOURCES}(\S+)$', files['boot/tccargs'].decode(), re.M)
    (out / 'kernel.args').write_text('\n'.join(
        ['-o /kernel.bin -nostdlib -static -Wl,-Ttext,c0100000 -Wl,--oformat,binary', FLAGS, *sources]) + '\n')
    (out / 'sched.args').write_text(f'-c -o /sched.o {FLAGS} kernel/sched.c\n')
    print(f'{len(sources)} files to compile; from the CD: {" ".join(sorted(taken))}')


if __name__ == '__main__':
    main()
