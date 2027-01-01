# 0006 Change the VM too

- Date: 2026-12-31
- Status: Decided (the order of the additions is still open)
- Decided by: maintainer

## Context

After [0001](0001-read-llvm-ir-not-wasm.md) the working proposal was to leave
the Pharo VM as it is released: translate the kernel for the stock VM and aim
for a small init. That is the quickest way to something that runs, and anyone
with a Pharo download could try the result. Its price is that the speed of
the kernel is set by what the stock VM happens to offer.

Rough numbers from the stock VM ([measurements](../measurements.md)):

- A 32-bit load or store on a `ByteArray` costs about 10 ns. It is a
  primitive call: one message send and five checks.
- A 32-bit multiplication whose product leaves the SmallInteger range costs
  about 520 ns, because the result becomes a heap-allocated large integer.
- The JIT does not compile a method with more than 60 literals. Every
  distinct function called from a C function costs one literal, so large
  kernel functions would be interpreted.

## Decision

Change the VM as well, and go for speed.

- If the VM is the architecture, then its instruction set is part of the
  port. Designing instructions for the kernel (linear memory access, 32-bit
  arithmetic, interrupt masking) is the most interesting part of treating a
  VM as a machine, not a detour from it.
- The proposal above was again the "fast and safe" choice. Counting what the
  result is worth, as in 0001, the combined approach is better.
- The kernel must still run on a VM without the additions, only slower. The
  translator chooses, when it creates a method, between an encoding that uses
  the new instructions and one that runs on any released VM. A method that
  contains a new instruction cannot run on a stock VM ("unknown bytecode"),
  so the choice is made at creation time, not at run time.

What is added, in which layer of the VM, is in
[design/vm-changes.md](../design/vm-changes.md). Where the changes are kept
is [0007](0007-pharo-vm-fork-rebased-branch.md).

## Options not taken

- **Stock VM only.** Described above. It stays as the fallback encoding.
- **Speed only through tricks on the stock VM** (splitting multiplications
  into 16-bit halves, keeping methods under 60 literals). These are needed
  for the fallback anyway, but as the main line they bend the translator
  around limits that one line in the VM removes.
- **An LLVM backend first** ([0002](0002-llvm-backend-later.md)).

## Open

The order of the additions. The recommendation is: first a limit constant
(the smallest change, to settle how a change is built, tested and measured),
then memory access (given up in the form planned: [0019](0019-the-vm-knows-the-linear-memory.md)), then
the 64-bit instructions and multiplication. Inline arithmetic between two
variables in the JIT stood second for a while; it was measured on a changed
VM and not taken ([experiment](../../experiments/jit-inline-add.md)).

## When to turn back

- An addition breaks the VM (an image does not start, an upstream test
  fails): drop that commit; the translator falls back to the stock encoding.
- Rebasing keeps conflicting: rewrite the change so that it touches no
  upstream file, or send it upstream.
- Rebuilding the VM keeps costing more than it gains: keep only the
  additions with the largest measured effect.
