# 0013 What spans repositories lives in the entry repository

- Date: 2026-12-31
- Status: Decided. All of the layout below exists except `patches/`, which was
  not needed
- Decided by: maintainer

## Context

Besides the code of each part there are things that belong to no single
part: the documentation, the site built from it, scripts that run a job
across several repositories, the build of the whole system and the record of
which versions worked together. They need one home, and each repository
should still be usable without the others. A second, independent review of
the question arrived at the same home.

## Decision

The entry repository holds what spans repositories.

**The test:** something belongs here if it cannot run without fetching two
or more of the repositories. Something that runs with one repository belongs
in that repository. `llvm2pharo` therefore keeps its own tests, scripts and
measurements, and can be cloned and used alone.

**Fetching goes one way.** Only the entry repository fetches the others. The
CI of `llvm2pharo` and of `pharo-vm` never fetches the entry repository.

**Layout of the root:**

| Path | What |
|---|---|
| `docs/` | The documentation ([0010](0010-documentation-lives-here.md)) |
| `site/` | The documentation site built from `docs/` (Astro with Starlight) |
| `tools/<job>/` | One directory per job that involves several repositories, named after the job (`kernel-bitcode`, `census`), not after where it runs |
| `checks/` | Comparisons that need the kernel's sources, such as kernel `lib/` code against its reference run |
| `patches/<project>/` | Patches for other projects. None so far: musl is a fork, busybox is unchanged |
| `experiments/` | Trials that are kept for the record |
| `build.sh`, `versions.lock` | Fetch, build and run everything; the combination that worked ([0008](0008-four-repositories.md)) |

**Publishing the site.** `site/` is built and published by a workflow in
one more repository,
[linux-pharo/linux-pharo.github.io](https://github.com/linux-pharo/linux-pharo.github.io),
which holds nothing else: GitHub serves a site at the root of
<https://linux-pharo.github.io/> only from a repository of that name. It
fetches this repository; nothing here fetches it.

Rules for `tools/`:

- Jobs do not call each other. A job receives the locations of the other
  repositories through environment variables.
- The body of a heavy job is a shell script. Where it runs on rented compute
  ([0014](0014-where-heavy-work-runs.md)), that is one thin launcher file
  which calls the script.
- No `package.json` or `pyproject.toml` at the root. A directory that needs
  a package manager (the site) keeps its files inside itself.

**Licensing.** The `LICENSE` at the root stays the full MIT text. Material
derived from the kernel (`checks/kernel-lib/`) and patches
(`patches/<project>/`) is confined to those two directories and marked there:
an SPDX line in each file, the license text in `LICENSES/GPL-2.0-only.txt`,
and one sentence in the README.

**`versions.lock`** is plain `KEY=value` lines. It records the commits of the
other repositories and the minimal image that runs the kernel. It does not
repeat the development image version that `llvm2pharo` already pins for
itself.

**The forks get no workflows.** `pharo-vm` and `linux` stay close to
upstream; the CI that builds the VM lives in `.github/workflows/` of the
entry repository and names the version to build.

## Options not taken

- **A repository per kind of tooling** (a site repository, a tools
  repository). More repositories to keep in step, for things that change
  together with the documentation and the version lock.
- **Put shared scripts into the repository that uses them most.** Whichever
  repository that is would then depend on the others being checked out next
  to it, and could no longer be used alone.

## What this costs

The entry repository is not documentation only: it has a site build and
scripts with their own dependencies. They stay in their own directories so
that reading `docs/` on GitHub needs none of them.

## When to turn back

When someone outside the project wants to use one of the tools alone, split
that directory into a repository of its own with `git subtree split`, which
keeps its history.
