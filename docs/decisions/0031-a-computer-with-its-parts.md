# 0031 A computer with its parts

- Date: 2027-01-02
- Status: Working plan, built
- Decided by: Maintainer

## Context

The Linux in the image began as a kernel that boots, prints and ends. What it
could use had to be asked for, one option at a time: `/dev/kvm` was off twice,
by a configuration and by an argument ([0029](0029-dev-kvm-is-the-hosts.md)).
The maintainer finds the project worth more when it starts like a physical
computer.

## Decision

**Parts are there from the start.** Whoever starts this Linux finds what a
computer has. A part that the host cannot give is missing without a word, as
`/dev/kvm` is on a processor that cannot do it.

**/dev/kvm is on by default** where the user who starts Pharo may open the
host's. This replaces "off by default, twice" of
[0029](0029-dev-kvm-is-the-hosts.md); `KVM=0` leaves it out. That user can
run guests on the real processor anyway, and now the programs of this Linux
that are allowed to open the file can too. It belongs to root there.

**A container gets a device when it is asked for**, as everywhere:
`docker run --device /dev/kvm`. The computer has it, the container does not.

**The kernel of the quick checks stays small.** What costs more than a few
percent of its size (disks, network, users) is in the kernel of the computer
only.

**A small synchronous disk** instead of `virtio-blk`
([computer.md](../design/computer.md#the-disk)).

## When to look at it again

When the options make the computer so much slower to start than the small
kernel that people use the small one.
