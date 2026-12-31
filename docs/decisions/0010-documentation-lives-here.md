# 0010 Documentation lives in the entry repository

- Date: 2026-12-31
- Status: Decided
- Decided by: maintainer

## Context

The first public repository was `llvm2pharo`, so the first decision records
and the log were written there. Most of them are not about the translator:
they are about the route from C to Pharo, the VM, the images, the scope, the
repositories. A reader who arrives at the VM fork or the kernel fork would
not look for the reasons in the translator's `docs/`.

The entry repository was planned for later
([0008](0008-four-repositories.md)), when the first build script would be
needed.

## Decision

Create the entry repository now and keep all project documentation in it.

- `docs/design/`: the design of the whole system.
- `docs/decisions/`: the decision records, including the five that began in
  `llvm2pharo` (moved here with their numbers).
- `docs/log.md`: one dated log with a heading per repository.
- `docs/measurements.md`: the numbers.
- Every other repository keeps a README only: what it is, how to use it,
  what works there, and a link here.

A fact has one home. If a README needs a reason, it links to the record
instead of repeating it.

## Options not taken

- **Each repository documents itself.** Decisions that span repositories
  would be recorded in whichever repository existed first, and the forks
  would carry documentation that upstream does not have, which makes their
  diffs against upstream noisier.
- **A separate documentation or website repository.** One more repository to
  keep in step; `docs/` of the entry repository can be published as a site
  later if that is wanted.
- **The organization profile (`.github`).** Suited to a short description,
  not to a body of design documents.

## What this costs

A change in `llvm2pharo` that deserves a log entry or a decision record is
now two commits in two repositories. The log entry names the commit it
describes when that matters.
