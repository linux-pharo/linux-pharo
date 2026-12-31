# 0013 What spans repositories lives in the entry repository

- Date: 2026-12-31
- Status: Decided
- Decided by: maintainer

## Context

Besides the code of each part there are things that belong to no single
part: the documentation, the site built from it, scripts that run a job
across several repositories, the build of the whole system and the record of
which versions worked together. They need one home, and each repository
should still be usable without the others.

## Decision

The entry repository holds what spans repositories:

| Path | What |
|---|---|
| `docs/` | The documentation ([0010](0010-documentation-lives-here.md)) |
| `site/` | The documentation site built from `docs/` (Astro with Starlight) |
| `tools/` | Scripts for jobs that involve more than one repository: jobs run on rented compute ([0014](0014-where-heavy-work-runs.md)), counting the whole kernel and comparing the results |
| `build.sh`, `versions.lock` | Fetch, build and run everything; the combinations that worked ([0008](0008-four-repositories.md)) |

Of these, only `docs/` is on the main branch today. The site is being built
on a branch; the others do not exist yet.

What only one repository uses stays in that repository. In particular
`llvm2pharo` keeps its own tests, scripts and measurements, so that it can
be cloned and used alone.

## Options not taken

- **A repository per kind of tooling** (a site repository, a tools
  repository). More repositories to keep in step, for things that change
  together with the documentation and the version lock.
- **Put shared scripts into the repository that uses them most.** Whichever
  repository that is would then depend on the others being checked out next
  to it, and could no longer be used alone.

## What this costs

The entry repository is no longer documentation only: it will have a site
build and scripts with their own dependencies. They stay in their own
directories so that reading `docs/` on GitHub needs none of them.
