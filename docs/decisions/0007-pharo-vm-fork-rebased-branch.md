# 0007 The VM changes live on a rebased branch of a fork

- Date: 2026-12-31
- Status: Decided (the fork was created and the branch first pushed on
  2026-12-31; the questions under "Open" have since been answered)
- Decided by: maintainer

## Context

[0006](0006-change-the-vm-too.md) means carrying changes to
[pharo-project/pharo-vm](https://github.com/pharo-project/pharo-vm) for as
long as the project lives. Upstream keeps moving, and the maintainer of this
project also sends ordinary pull requests there. The changes need a home that
can follow upstream without turning into a diverged copy.

## Decision

- `linux-pharo/pharo-vm` is a fork of pharo-project/pharo-vm. The changes are
  commits on a branch named `linux-pharo`, cut from upstream's default branch
  (`pharo-12`). Nothing is committed on the fork's copy of the default
  branch.
- The branch follows upstream by **rebase**, not by merge. The branch is then
  always "upstream plus a short list of commits", and a change that was
  accepted upstream drops out by itself on the next rebase
  ([git-rebase](https://git-scm.com/docs/git-rebase) omits commits whose
  change is already upstream).
- The fork is created when the first change works and its effect has been
  measured before and after.

Rules that keep the rebase cheap:

- One change is one commit, so a conflict always belongs to one change.
- Prefer new classes and extension methods in a package of our own over
  edits to upstream methods. Where an upstream method must change, the edit
  is one line that calls new code, in a commit of its own.
- A fix that upstream needs too (a bug, a generally useful option) is sent
  upstream from a separate branch and removed from `linux-pharo` once merged.
- Before each rebase the old tip gets a tag (`linux-pharo-<date>`). The
  rebase is followed by a forced push, and the record of version
  combinations that worked must keep pointing at commits that still exist.
- Generated C, built VMs and local paths are never committed.

The procedure for catching up (fetch, tag, rebase, check method order, build,
boot an image, test, measure, record) is in
[design/vm-changes.md](../design/vm-changes.md#keeping-up-with-upstream).

## Options not taken

- **Merge upstream into the branch.** No forced pushes, but the changes end
  up spread through merge commits and it becomes hard to say what the port
  adds to the VM.
- **A branch in the maintainer's personal fork.** That fork holds the
  branches of upstream pull requests; a branch that is force-pushed after
  every rebase should not sit among them, and the project's repositories
  belong in one place.
- **A patch series in the entry repository.** Works for a few small patches
  (it is what this project plans for musl and busybox), not for changes to
  the interpreter and the JIT that have to be built and tested in place.

## Open

Both questions that were open when this record was written are answered.

- Whatever this work finds that is useful to upstream's own users is sent
  upstream actively: fixes, reports and comments, not only what the branch
  itself needs. A contribution has a reproduction, does one thing, comes
  with a test, is checked against existing reports first, and says what was
  not verified. It is prepared and checked with a Pharo 14 image
  ([0012](0012-build-on-pharo-15.md)). What only this port needs, such as
  instructions for the kernel, stays on the branch.
- Commits written with an AI model carry a `Co-Authored-By:` line on the
  `linux-pharo` branch and in pull requests to upstream alike.

## When to turn back

See [0006](0006-change-the-vm-too.md#when-to-turn-back).
