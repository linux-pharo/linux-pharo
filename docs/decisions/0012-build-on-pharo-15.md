# 0012 Build on Pharo 15; send upstream VM changes from Pharo 14

- Date: 2026-12-31
- Status: Decided
- Decided by: maintainer

## Context

The first day's work used Pharo 14, the stable release
([v14.0.0](https://github.com/pharo-project/pharo/releases/tag/v14.0.0),
published 2026-10-26), because that is what the download script hands out.
Pharo 15 is the version under development: `Pharo15` is the default branch
of [pharo-project/pharo](https://github.com/pharo-project/pharo), and
snapshot images are published per build.

The project will take a long time to reach its goal, and it depends on parts
of Pharo that are still moving (the bytecode assembler `IRBuilder` was
recently renamed to `OCIRBuilder`, for example).

## Decision

- **The project's base is Pharo 15.** The translator, the Pharo side of the
  kernel and the image that runs the kernel are developed and tested on a
  Pharo 15 image.
- **The image is pinned.** A specific build, with its checksum, is recorded
  and used by everyone and by CI. It is raised deliberately from time to
  time, not followed automatically.
- **Changes proposed to upstream pharo-vm are prepared and checked with a
  Pharo 14 image.** Upstream's build generates the VM's C code with a
  Pharo 14 image (`cmake/vmmaker.cmake` downloads one), so that is the
  environment a pull request has to work in.

What supports it: llvm2pharo's test suite (20 tests) passes on Pharo 15.0
build 394, checked on 2026-12-31.

## Options not taken

- **Stay on Pharo 14 until 15 is released.** A stable base, but the project
  would be written against interfaces that are already being replaced, and
  would meet all the changes at once later.
- **Follow the newest Pharo 15 build without pinning.** Every breakage in a
  development snapshot would stop the project's own work and make results
  hard to reproduce.

## What this costs

- The measurements of the first day were taken on Pharo 14 and say so. They
  are not repeated for Pharo 15 here; numbers that decisions depend on will
  be measured again on the pinned image.
- Statements in the design that were checked "in the image" were checked in
  a Pharo 14 image, and source links point at the `Pharo14` branch. They are
  expected to hold on 15 but have not been re-checked one by one.
- Two Pharo versions are in use at once: 15 for the project, 14 for
  generating the VM and for upstream pull requests.

## When to turn back

If a Pharo 15 snapshot cannot be made to work for something the project
needs (for example the minimal image for the run image), that part uses
Pharo 14 until it can.
