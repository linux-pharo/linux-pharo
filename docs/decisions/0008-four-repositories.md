# 0008 Four repositories under one organization

- Date: 2026-12-31
- Status: Decided (what goes where in detail, and the license of the Pharo
  side, are working plans)
- Decided by: maintainer

## Context

The project consists of a translator, changes to the Pharo VM, a port inside
the kernel tree, and the Pharo code and build steps that tie them together.
Two of these are changes to large existing projects with their own licenses.
The first plan put the translator into the entry repository. It was
redrawn after [0006](0006-change-the-vm-too.md) and
[0003](0003-two-images.md).

## Decision

The code lives in the GitHub organization
[linux-pharo](https://github.com/linux-pharo), in four repositories, created
in this order:

| Repository | Holds | Kind | License | Created when |
|---|---|---|---|---|
| `llvm2pharo` | The translator: the binding to libLLVM, the translator proper, the writer and the loader of the method file, the C runtime (linear memory, 64-bit arithmetic, intrinsics), small C tests with their reference runs | New | MIT | First (exists) |
| `pharo-vm` | The VM changes, on the branch `linux-pharo` ([0007](0007-pharo-vm-fork-rebased-branch.md)) | Fork of pharo-project/pharo-vm | MIT (upstream's) | The first change works and is measured (exists) |
| `linux-pharo` | The entry point and everything that spans repositories ([0013](0013-shared-tooling-lives-in-the-entry-repository.md)): documentation, and later `build.sh` (fetch, build, run, test everything), `versions.lock`, the Pharo side of the kernel (memory, tasks, interrupts, clock, console), the recipe for the run image, patches for musl and busybox, the initramfs, the end-to-end CI | New | MIT; patches carry the license of what they patch | Exists for documentation ([0010](0010-documentation-lives-here.md)); code arrives when the whole kernel is first put through the translator |
| `linux` | `arch/pharo` and drivers, on one branch per kernel version (`pharo-7.0` style), on top of that version's tag | Fork of torvalds/linux | GPL-2.0 | Work on the first `printk` starts. Until then the build fetches kernel sources from upstream |

The translator is a repository of its own from the start because:

- All code of the first weeks is translator code; there is no kernel side yet.
- The translator and the Pharo side of the kernel are loaded into different
  images ([0003](0003-two-images.md)).
- An MIT tool stays free of C taken from the GPL kernel.

How the repositories are tied together:

- `versions.lock` in the entry repository records a combination that worked:
  commits or tags of `pharo-vm`, `llvm2pharo` and `linux`, the upstream base,
  the musl and busybox tags, the LLVM version, and the number and checksum of
  the minimal Pharo image. Only the end-to-end CI changes it.
- `build.sh` fetches exactly what `versions.lock` names, with an option to
  use local clones next to it.
- The forks that are rebased (`pharo-vm`, `linux`) get a tag on the old tip
  before each rebase, and `versions.lock` points at tags. The repositories
  that only grow (`llvm2pharo`, the entry) are never force-pushed.
- No git submodules: a rebase would remove the commit a submodule points at,
  and a submodule would pull the kernel with its whole history.
- The kernel fork is fetched shallow, only the commits on top of the
  version tag. torvalds/linux is about 6.7 GB on GitHub. This is how
  Linux/Wasm's
  [build script](https://github.com/joelseverin/linux-wasm/blob/master/linux-wasm.sh)
  fetches its forks:

  ```sh
  git clone -b pharo-7.0 --shallow-exclude=v7.0 --single-branch --no-tags https://github.com/linux-pharo/linux.git
  git -C linux fetch --deepen=1 --no-tags
  ```

  `build.sh` goes one step further: `versions.lock` names one commit of
  the fork, and the script fetches that commit alone
  (`git fetch --depth 1 <url> <commit>`). It needs no version tag in the
  fork and gets exactly what was tested; the checkout is about 2 GB of
  files and no history.

How other projects split their repositories is compared in
[design/prior-art.md](../design/prior-art.md#how-others-split-their-repositories).

Working plan for the license of the Pharo side: MIT, as Pharo and pharo-vm
are. MIT code can be distributed together with GPL code, so a built
`vmlinux.image` would be distributed as GPL-2.0 as a whole. This has not been
checked by a lawyer.

## Options not taken

- **One repository: everything inside the kernel fork**, as LKL does with
  `arch/lkl` and `tools/lkl`. A change across the boundary is one commit, but
  the tool is buried in a tree of several gigabytes and inherits its license.
  Kept as a fallback for the Pharo side of the kernel only.
- **The translator inside the entry repository.** The first plan. Dropped for
  the three reasons above.
- **Own repositories for musl and busybox.** Linux/Wasm carries one patch for
  each; patches in the entry repository are enough until they need rebasing.
- **A repository for binaries.** Images and VMs go to the releases of the
  entry repository, not into git.

Repositories that may be added: `.github` (the organization profile),
`llvm-project` (only if a backend is written,
[0002](0002-llvm-backend-later.md)), `talks`.

## Since then

There are more repositories than four, each made for the same reasons. musl
became a fork, [musl-pharo](https://github.com/linux-pharo/musl-pharo),
because its port is more than a patch. busybox needs no change, so it has
neither a patch nor a repository. The network projects
([mininet-pharo](https://github.com/linux-pharo/mininet-pharo),
[gns3-pharo](https://github.com/linux-pharo/gns3-pharo),
[p4-pharo](https://github.com/linux-pharo/p4-pharo)) work without Linux, so
they are apart. Built VMs are in the releases of the VM fork. The list of all
of them is in the [README](../../README.md#repositories).

## What this costs, and when to turn back

A change to the boundary between the translator and the Pharo side of the
kernel is two commits in two repositories plus a new `versions.lock`.

- If that becomes heavy: build with local clones first. If it stays heavy,
  move the Pharo side of the kernel into `llvm2pharo` as a separate package,
  or into `tools/pharo/` of the kernel fork.
- If the kernel fork is too heavy to clone locally or in CI: drop the fork
  and keep `arch/pharo` as a patch series in the entry repository.
- If an unmodified clang cannot compile the kernel to bitcode: use the LLVM
  fork of Linux/Wasm as it is instead of creating our own.
