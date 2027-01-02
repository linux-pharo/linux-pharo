#!/usr/bin/env python3
"""What is left of a disk when the power fails?

    crash.py RECORD BEFORE OUT COUNT [SEED]

RECORD is what LPRecordedDisk wrote while a kernel used two disks: number 0
with the file system, number 1 whose first block is a counter. BEFORE is the
image of disk 0 from before that. For COUNT moments, spread over the record,
this makes the disk as it may look when the power fails there: everything
that a flush had finished, and of what was written after it any part, in
any order. Then e2fsck repairs it, as at the next start, and a second look
has to find nothing wrong; and every file that the counter says was flushed
has to be there with its contents.

Exit status: 0 when all COUNT disks were repaired and complete.
"""
import os
import random
import struct
import subprocess
import sys

SECTOR = 512


def entries(path):
    with open(path, "rb") as record:
        while head := record.read(20):
            kind, disk, sector, count = struct.unpack("<IIQI", head)
            yield kind, disk, sector, record.read(count)


def check(disk, rounds):
    """Repair the image and answer what is wrong with it after that."""
    first = subprocess.run(["e2fsck", "-fy", disk], capture_output=True, text=True)
    second = subprocess.run(["e2fsck", "-fn", disk], capture_output=True, text=True)
    if first.returncode > 1 or second.returncode != 0:
        return f"e2fsck: {first.returncode}, then {second.returncode}\n{first.stdout}{second.stdout}"
    # What the writer of checks/disk/init leaves after that many rounds.
    # One of every three goes again in the round after its own, which may have begun.
    wanted = [n for n in range(rounds) if n % 3 != 1]
    script = "".join(f"cat /many/round{n}\n" for n in wanted)
    found = subprocess.run(["debugfs", "-f", "/dev/stdin", disk], input=script, capture_output=True, text=True).stdout
    for n in wanted:
        if f"round {n} of the writer\n" not in found:
            return f"/many/round{n} is missing after {rounds} rounds"
    return None


def main():
    record, before, out, count = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
    dice = random.Random(int(sys.argv[5]) if len(sys.argv) > 5 else 1)
    log = list(entries(record))
    moments = sorted(dice.randrange(len(log) + 1) for _ in range(count))
    durable = bytearray(open(before, "rb").read())
    pending = {0: [], 1: []}
    rounds = position = bad = replayed = 0
    for moment in moments:
        while position < moment:
            kind, disk, sector, data = log[position]
            position += 1
            if kind == 1:
                pending[disk].append((sector, data))
                continue
            for sector, data in pending[disk]:
                if disk == 0:
                    durable[sector * SECTOR:sector * SECTOR + len(data)] = data
                elif sector == 0:
                    rounds = int(data.split(b"\n")[0])
            pending[disk] = []
        # Some of the rest arrived, one sector at a time and in any order.
        disk = bytearray(durable)
        pieces = [(s + i // SECTOR, d[i:i + SECTOR]) for s, d in pending[0] for i in range(0, len(d), SECTOR)]
        share = dice.choice([0, 0.1, 0.5, 0.9, 1])
        kept = [piece for piece in pieces if dice.random() < share]
        for sector, data in kept:
            disk[sector * SECTOR:sector * SECTOR + SECTOR] = data
        with open(out, "wb") as file:
            file.write(disk)
        replayed += 1
        problem = check(out, rounds)
        if problem:
            bad += 1
            print(f"crash: after entry {moment} of {len(log)}, {len(kept)} of {len(pieces)} sectors kept: {problem}")
    flushes = sum(1 for kind, *_ in log if kind == 2)
    print(f"crash: {replayed} power failures in {len(log)} entries with {flushes} flushes, {bad} not repaired or incomplete")
    os.unlink(out)
    return bad != 0


sys.exit(main())
