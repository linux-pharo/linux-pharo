#!/usr/bin/env python3
"""report.py WORK...: a table of what the boots in each WORK measured.

One row for each test, one column for each WORK: the middle of the boots,
and the least and the most. Rates are in MB/s (1,000,000 bytes), round trips
in microseconds, median / 90%. The last row checks the kernel's clock: its
microseconds of all tests, divided by those of the host in the log.
"""
import collections
import pathlib
import re
import statistics
import sys

LINE = re.compile(r"^ *([\d.]+) speed: (\S+) (?:(\d+) bytes/s \(\d+ bytes in (\d+) us|(\d+) us median, (\d+) us 90%)")
BEGIN = re.compile(r"^ *([\d.]+) speed: measuring (\S+)")


def read(work):
    found, inside, outside, begun = collections.defaultdict(list), 0.0, 0.0, 0.0
    for log in sorted(pathlib.Path(work).glob("speed-[0-9]*.log")):
        for line in log.read_text(errors="replace").splitlines():
            if begin := BEGIN.match(line):
                begun = float(begin[1])
            if not (match := LINE.match(line)):
                continue
            if match[3]:
                found[match[2]].append((int(match[3]) / 1e6,))
                if "-one-" in match[2]:  # no other program is started in between
                    inside += int(match[4]) / 1e6 + 1.0  # and the second of warm-up
                    outside += float(match[1]) - begun
            else:
                found[match[2]].append((int(match[5]), int(match[6])))
    return found, inside / outside if outside else 0


def cell(values):
    if not values:
        return "-"
    columns = list(zip(*values))
    if len(columns) == 2:
        return " / ".join(f"{statistics.median(c):.0f} ({min(c)}-{max(c)})" for c in columns) + " us"
    return f"{statistics.median(columns[0]):.1f} ({min(columns[0]):.1f}-{max(columns[0]):.1f})"


def main():
    works = sys.argv[1:]
    if not works:
        sys.exit(__doc__)
    results = [read(work) for work in works]
    print("| Test | " + " | ".join(pathlib.Path(work).name for work in works) + " |")
    print("|---" * (len(works) + 1) + "|")
    for name in dict.fromkeys(name for found, _ in results for name in found):
        print(f"| `{name}` | " + " | ".join(cell(found[name]) for found, _ in results) + " |")
    print("| clock of the kernel / of the host | " + " | ".join(f"{clock:.3f}" for _, clock in results) + " |")


if __name__ == "__main__":
    main()
