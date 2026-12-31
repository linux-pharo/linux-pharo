# 0014 Where heavy work runs

- Date: 2026-12-31
- Status: Decided
- Decided by: maintainer

## Context

The work so far ran on one small shared machine (Linux aarch64, 2 cores).
Building the VM takes about ten minutes there when it is idle, the
measurements are noisy because other work runs beside them, and translating
or counting a whole kernel will need far more than that.

## Decision

Three places, by kind of work:

- **GitHub Actions** for what runs on every change: building the VM, the
  tests, the site. Standard hosted runners are free for public repositories,
  and the Linux ones have 4 cores and 16 GB of memory on both x64 and arm64
  ([GitHub documentation](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)).
- **[Modal](https://modal.com/)** for one-off jobs that want many cores at
  once, such as putting the whole kernel through the translator. Used within
  the monthly credits of the free plan
  ([pricing](https://modal.com/pricing)); its images are x86_64 by default
  ([documentation](https://modal.com/docs/guide/images)). Credentials are
  never stored in a repository.
- **The local machine** for small checks only.

## Options not taken

- **Keep everything on the local machine.** Free and at hand, but too small
  for the kernel, and its numbers depend on what else is running.
- **Self-hosted runners.** A machine to maintain, and a self-hosted runner on
  a public repository runs code from anyone's pull request.
- **Paid larger runners.** Not needed while the free runners and credits are
  enough.

## What this costs

- Numbers from different places are not comparable with each other. A
  measurement states where it ran, and comparisons are made within one place.
- Hosted runners and rented containers are x86_64 or arm64 machines of
  someone else's choosing. Anything that depends on the processor (the JIT
  back ends) is tested on both architectures.

## When to turn back

If the free allowances stop being enough for the kernel-sized jobs, decide
then between paying and running those jobs less often; nothing is paid for
without asking the maintainer.
