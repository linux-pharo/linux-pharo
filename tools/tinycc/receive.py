#!/usr/bin/env python3
"""Take the files that init.c sent out of the log of a console.

    tools/tinycc/receive.py LOG OUT

Writes each file to the directory OUT under its own path, and says how
many bytes it has. Ends with 1 when a file is not whole.
"""
import base64
import pathlib
import re
import sys


def main():
    log, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    name, lines, bad = None, [], 0
    for line in log.read_text(errors='replace').splitlines():
        line = line.strip()
        if begin := re.fullmatch(r'build: begin (\S+)', line):
            name, lines = begin[1], []
        elif end := re.fullmatch(r'build: end (\S+), (\d+) bytes', line):
            data = b''.join(base64.b64decode(each) for each in lines)
            whole = end[1] == name and len(data) == int(end[2])
            path = out / end[1].lstrip('/')
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            print(f'{end[1]}: {len(data)} bytes' + ('' if whole else f', NOT the {end[2]} that were sent'))
            bad += not whole
            name = None
        elif name and re.fullmatch(r'[A-Za-z0-9+/]+=*', line):
            lines.append(line)
    return 1 if bad or name else 0


if __name__ == '__main__':
    sys.exit(main())
