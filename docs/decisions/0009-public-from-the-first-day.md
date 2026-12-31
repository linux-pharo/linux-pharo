# 0009 Public from the first day, and in English

- Date: 2026-12-31
- Status: Decided
- Decided by: maintainer

## Context

The two forks ([0008](0008-four-repositories.md)) are public whether we want
it or not: a fork of a public repository is public and cannot be made
private on its own
([GitHub documentation](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/working-with-forks/about-permissions-and-visibility-of-forks)).
The open question was the two new repositories. The working proposal was to
publish the translator once its first function ran correctly, so that
visitors would find something that works.

## Decision

Every repository is public from the day it is created.

- The process is worth recording. A commit history survives a later
  publication, but a repository that starts private gets tidied before it is
  shown, and the hesitations disappear. Turns such as "it was going to be
  WebAssembly and became LLVM" are what a later reader will look for.
- Hiding had little to gain: half of the repositories are public anyway, and
  public repositories get free CI on standard runners
  ([GitHub documentation](https://docs.github.com/en/billing/concepts/product-billing/github-actions))
  and can fetch each other without credentials.
- People from the Pharo and LLVM communities can look early.

Rules that follow from being read while unfinished:

- The top of each README says what works and what does not, and is corrected
  whenever that changes.
- Decisions are recorded with their date and the options not taken
  ([0010](0010-documentation-lives-here.md) says where).
- Failed attempts are not deleted. History is not squashed to hide them.
- Commits written with an AI model say so with a `Co-Authored-By:` line, in
  every repository and in pull requests to upstream projects
  ([0007](0007-pharo-vm-fork-rebased-branch.md#open)).
- Before every push: check for credentials and for paths of the machine the
  work was done on. No private conversation, personal address or local path
  goes into documents or commit messages.
- Everything public is written in English, without exception: READMEs,
  documentation, code comments and class comments, commit messages,
  repository descriptions, issues, pull requests and release notes. Readers
  are expected to come from the Pharo, LLVM and kernel communities.

## Options not taken

- **Publish each new repository when its first result works.** Shows a
  working state on arrival, at the price of no outside eyes until then and a
  cleaned-up beginning.
- **Keep the new repositories private until a shell runs.** The same, for
  much longer.

## When to turn back

A name or a convention that turns out to clash with an upstream project's
customs is fixed in public, after deciding whether the work will be proposed
upstream at all; it is not a reason to take anything private.
