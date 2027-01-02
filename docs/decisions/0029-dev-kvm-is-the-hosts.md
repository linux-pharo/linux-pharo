# 0029 /dev/kvm is the host's, passed on

- Date: 2027-01-02
- Status: Working plan, built
- Decided by: Maintainer asked for the device; the way was chosen by
  independent reviews, to whom the maintainer delegates choices of this kind

## Context

Programs of the Linux in the image should find a `/dev/kvm`. That can mean
two things: pass on the KVM of the computer that the image runs on, or write
a machine in Smalltalk behind the same interface.

## Decision

**Pass the host's on.** The guest runs on the real CPU. The memory of a
program is a `ByteArray`, whose bytes the host can use in place, so there is
nothing to copy and no processor to imitate.

**The image decides, the kernel only carries.** The driver in `arch/pharo`
passes requests on unread. Which requests exist, how large a structure is and
what an address may be is known in one place, in Pharo. Not taken: KVM's
structures in the driver. It would have needed them twice, and the check of an
address has to be made where the memory is. One request is an exception,
`KVM_IOEVENTFD`: what it names is a file of the kernel in the image, and the
kernel answers it ([kvm.md](../design/kvm.md#kvm_ioeventfd)).

**The image hands it over**: a machine has the device when it was given an
`LPKvm` before it started. Whether that happens by default is
[0031](0031-a-computer-with-its-parts.md).

**A copy of `struct kvm_run`** instead of shared pages
([kvm.md](../design/kvm.md#struct-kvm_run)).

Not taken: a processor written in Smalltalk. It would work on every computer
and be slower by orders of magnitude, and programs that do that exist already
([guest-systems.md](../design/guest-systems.md)).

## Consequences

- Guests run where the host has KVM and lets the user open it, and they are
  for the host's architecture.
- It needs threaded FFI and a few instructions of machine code for each
  architecture, so the minimal image does not have it.

## When to look at it again

If a VM primitive for memory at the beginning of a page, or for running a
guest, is wanted for speed: [the numbers](../measurements.md#guests-on-the-real-cpu)
say what an exit costs.
