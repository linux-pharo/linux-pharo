# 0015 arch/pharo starts from mainline, not from Linux/Wasm

- Date: 2027-01-01
- Status: Decided
- Decided by: two independent reviews that agreed (the maintainer delegates
  choices of this kind to them)

## Context

The kernel side needs a tree to start in. Two candidates:

- **Linux/Wasm** ([joelseverin/linux](https://github.com/joelseverin/linux),
  branch `wasm-7.0`): a port that already compiles the kernel with clang for
  the triple this project borrows
  ([0005](0005-borrow-the-wasm32-triple.md)) and boots to a shell in a
  browser. The whole-kernel count of the translator was made on it
  ([tools/kernel-bitcode](../../tools/kernel-bitcode)).
- **Mainline** ([torvalds/linux](https://github.com/torvalds/linux)): no
  architecture there compiles for that triple, so `arch/pharo` is written
  from nothing, with the asm-generic headers.

## Decision

`arch/pharo` is written on top of a mainline release tag. The first branch
is `pharo-7.4`, on `v7.4`. Linux/Wasm stays what
[prior-art.md](../design/prior-art.md) made it: a port to read, not a base
to build on.

## Why

- **The shape is the opposite one.** Linux/Wasm cannot switch tasks, so it
  needs one host thread per task and selects `SMP` unconditionally; its
  interrupts, idle loop and process code follow from that. `arch/pharo` is
  one CPU with a real `switch_to`, which is the central bet of the design
  ([prior-art.md](../design/prior-art.md#what-we-take-from-whom)). Most of
  `arch/wasm` would have to be taken out again.
- **Little has to be written.** The kernel's `lib/` compiled against
  mainline with nine small headers of our own; everything else came from
  asm-generic ([checks/kernel-lib](../../checks/kernel-lib)). The first
  `arch/pharo` that compiles the whole of tinyconfig confirmed it; its size
  is in the [log](../log.md#linux).
- **No patched toolchain.** Linux/Wasm links with a wasm-ld that was taught
  linker scripts. This project does not link: objects are bitcode, joined
  with `llvm-link`, and the translator lays memory out from a table. An
  unpatched clang is enough.
- **Following upstream.** Our own commits on top of a release tag is the
  form that is rebased onto the next tag, as the VM fork is
  ([0007](0007-pharo-vm-fork-rebased-branch.md)). On top of Linux/Wasm, every
  rebase would wait for that port to move first, and would carry its
  changes to generic files.
- **What the result is worth.** An architecture that stands on mainline alone
  can be shown upstream and read by itself.

## Options not taken

- **Build on the `wasm-7.0` branch.** It compiles today and would have
  given a first `printk` sooner. Rejected for the reasons above; what it
  solved that we also need (the `mk_elfconfig` change, no ELF exports) is
  small and was redone here.
- **Mainline at the tip of a development tree.** A release tag is a fixed
  point that others can fetch shallowly
  ([0008](0008-four-repositories.md)).

## What this costs

- Everything Linux/Wasm already wrote for user space (the executable
  loader, the musl and busybox patches) has to be ported when that stage
  comes, not inherited.
- Two generic files are touched (`scripts/Makefile.clang`,
  `scripts/mod/mk_elfconfig.c`), a few lines each.

## When to turn back

If a later stage needs so much of `arch/wasm` that porting it piece by piece
costs more than rebasing onto it. Nothing seen so far points that way.
