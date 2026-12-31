# 0011 The name is linux-pharo

- Date: 2026-12-31
- Status: Decided
- Decided by: maintainer

## Context

The project and its GitHub organization were first named pharo-linux. Once
the outline of the project was clear, and while the organization still had no
repository, the maintainer asked whether the name was right.

## Decision

Rename everything to linux-pharo: the organization, the entry repository, the
branch in the VM fork, and the working names used in documents.

- pharo-linux reads as "Pharo for Linux". A search for it returns
  instructions for installing Pharo on Linux.
- Ports of the kernel are named `linux-<architecture>`:
  [linux-riscv](https://github.com/linux-riscv),
  [linux-m68k](http://www.linux-m68k.org/), and the kernel mailing lists
  follow the same pattern
  ([list of lists](https://subspace.kernel.org/vger.kernel.org.html)). The
  architecture here is `pharo`, as in `arch/pharo`.
- The rename was free at that moment: zero repositories, and the new name
  was not taken.

## Options not taken

- **Keep pharo-linux.** No work, but the name would keep describing a
  different thing.
- **Rename the organization but keep `pharo-linux` as the branch name in the
  VM fork**, on the grounds that from the VM's side the branch is "the one
  for Linux". Considered briefly; one name everywhere is easier to
  explain and to search for.

## Traces of the old name

The first commit of `llvm2pharo` says pharo-linux in its message. It is left
as it is; the second commit there is the rename.
