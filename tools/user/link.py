#!/usr/bin/env python3
"""Join the bitcode files of a user program into one executable for the Pharo machine.

    tools/user/link.py -o OUT [--libc LIB] FILE...

FILE... are bitcode files (clang -c -emit-llvm) and archives of them (.a). An
archive gives the members a static link would take. Without --libc the files
are joined and that is all. With --libc, LIB is the lib directory of a C library built as
bitcode (crt1.o and libc.a, see tools/user/README.md): crt1.o is added, and from
libc.a the members a static link would take, which are those that define a
symbol something already taken needs. Taking all of libc.a would be wrong, not
only large: a member that is not needed can define, strongly, what a needed one
defines weakly.

Then everything but _start is made local and what nothing reaches is dropped.

The machine has no linker of its own because it has no machine code: what this
writes is LLVM bitcode, which the image translates when the program is started.

    LLVM  where llvm-nm, llvm-link and opt are, as for the kernel's make: unset or 1 for
          the names as they are, -21 for llvm-nm-21, a path ending in / for that directory
"""
import argparse
import os
import pathlib
import subprocess
import sys
import tempfile


def tool(name):
    where = os.environ.get('LLVM', '1')
    if where == '1':
        return name
    return name + where if where.startswith('-') else where + name


def run(*command):
    return subprocess.run(command, check=True, text=True, capture_output=True).stdout


def symbols(paths):
    """What each bitcode file defines and what it needs: path -> (defined, weakly defined,
    needed). One llvm-nm for all of them; one per file takes most of a minute for a libc."""
    table = {str(path): (set(), set(), set()) for path in paths}
    for line in run(tool('llvm-nm'), '--format=posix', '--print-file-name', *table).splitlines():
        path, _, rest = line.partition(': ')
        fields = rest.split()
        if path not in table or len(fields) < 2:
            continue
        name, kind = fields[0], fields[1]
        strong, weak, needed = table[path]
        if kind == 'U':
            needed.add(name)
        elif kind in 'WV':
            weak.add(name)
        elif kind.isupper():
            strong.add(name)
    return table


LINKER_SYMBOLS = {'__tls_start', '__tls_end', '__tls_align', '__init_array_start', '__init_array_end',
                  '__fini_array_start', '__fini_array_end'}


def unpack(archive, directory):
    """Write the members of an ar archive (the GNU kind) to files and answer their paths
    in archive order. Read here and not with llvm-ar x, because libc.a holds members of
    the same name, which would overwrite each other."""
    data = archive.read_bytes()
    if data[:8] != b'!<arch>\n':
        sys.exit(f'{archive} is not an ar archive')
    paths, long_names, offset = [], b'', 8
    while offset + 60 <= len(data):
        name = data[offset:offset + 16].decode().rstrip()
        size = int(data[offset + 48:offset + 58])
        body = data[offset + 60:offset + 60 + size]
        offset += 60 + size + (size & 1)
        if name == '//':
            long_names = body
        elif name in ('/', '/SYM64/'):
            continue
        else:
            if name.startswith('/'):
                start = int(name[1:])
                name = long_names[start:long_names.index(b'/\n', start)].decode()
            path = directory / f'{len(paths):04d}-{name.rstrip("/")}'
            path.write_bytes(body)
            paths.append(str(path))
    return paths


def members_needed(roots, members):
    """The members of an archive that a static link of roots takes, in archive order."""
    table = symbols(members)
    provider = {}
    for strength in (0, 1):
        for member in members:
            for name in table[member][strength]:
                provider.setdefault(name, member)
    defined, needed, taken = set(), set(), []
    for strong, weak, wants in symbols(roots).values():
        defined |= strong | weak
        needed |= wants
    while True:
        missing = sorted(name for name in needed - defined if name in provider)
        if not missing:
            break
        member = provider[missing[0]]
        strong, weak, wants = table[member]
        taken.append(member)
        defined |= strong | weak
        needed |= wants
    return [member for member in members if member in taken], sorted(needed - defined)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('-o', dest='output', required=True)
    parser.add_argument('--libc', help='lib directory of a C library built as bitcode')
    parser.add_argument('files', nargs='+')
    arguments = parser.parse_args()
    with tempfile.TemporaryDirectory() as work:
        members = []
        for number, archive in enumerate(a for a in arguments.files if a.endswith('.a')):
            directory = pathlib.Path(work) / str(number)
            directory.mkdir()
            members += unpack(pathlib.Path(archive), directory)
        inputs = [name for name in arguments.files if not name.endswith('.a')]
        if arguments.libc:
            lib = pathlib.Path(arguments.libc).resolve()
            inputs.append(str(lib / 'crt1.o'))
            members += unpack(lib / 'libc.a', pathlib.Path(work))
        if members:
            taken, missing = members_needed(inputs, members)
            inputs += taken
            print(f'{len(taken)} of {len(members)} members of the archives', file=sys.stderr)
            # The translator defines these, as a linker would (L2PModuleCompiler).
            missing = [name for name in missing if name not in LINKER_SYMBOLS]
            if missing:
                print('left to the machine: ' + ' '.join(missing), file=sys.stderr)
        joined = str(pathlib.Path(work) / 'joined.bc')
        subprocess.run([tool('llvm-link'), '-o', joined, *inputs], check=True)
        subprocess.run([tool('opt'), '-passes=internalize,globaldce', '-internalize-public-api-list=_start',
                        '-o', arguments.output, joined], check=True)


if __name__ == '__main__':
    main()
