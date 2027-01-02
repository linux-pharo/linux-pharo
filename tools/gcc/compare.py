#!/usr/bin/env python3
"""Compare what the machine made with what this computer made, byte for byte.

    compare.py THERE KERNEL     THERE is what machine.sh left, KERNEL is WORK/gcc/kernel

Exit status: 0 when there is something and all of it is the same.
"""
import pathlib
import sys

there, kernel = pathlib.Path(sys.argv[1]) / 'linux', pathlib.Path(sys.argv[2])
same, different = [], []
for path in sorted(p for p in there.rglob('*') if p.is_file()):
    name = path.relative_to(there)
    (same if path.read_bytes() == (kernel / name).read_bytes() else different).append(str(name))
print(f'{len(same)} files are the same, {len(different)} are not' + ''.join('\n  ' + name for name in different))
sys.exit(0 if same and not different else 1)
