# Decisions

One file per decision: what was decided, when, by whom, why, and which options
were not taken. A decision that is later reversed is not deleted; a new record
supersedes it and says so.

"Maintainer" is the person who owns the project's direction. Records marked
"working plan" were proposed during development and stand until measured
otherwise. Parts of a decided record that are still open are listed under
"Open" in that record.

Records 0001 to 0005 were first written in the
[llvm2pharo](https://github.com/linux-pharo/llvm2pharo) repository and moved
here by [0010](0010-documentation-lives-here.md).

| Record | Status |
|---|---|
| [0001 Read LLVM IR; do not go through WebAssembly](0001-read-llvm-ir-not-wasm.md) | Decided |
| [0002 An LLVM backend comes later, if at all](0002-llvm-backend-later.md) | Working plan |
| [0003 Two images: one for the tool, one to run](0003-two-images.md) | Working plan |
| [0004 The scope is what Linux needs](0004-scope-is-what-linux-needs.md) | Decided |
| [0005 Borrow the wasm32 triple](0005-borrow-the-wasm32-triple.md) | Working plan |
| [0006 Change the VM too](0006-change-the-vm-too.md) | Decided |
| [0007 The VM changes live on a rebased branch of a fork](0007-pharo-vm-fork-rebased-branch.md) | Decided |
| [0008 Four repositories under one organization](0008-four-repositories.md) | Decided |
| [0009 Public from the first day, and in English](0009-public-from-the-first-day.md) | Decided |
| [0010 Documentation lives in the entry repository](0010-documentation-lives-here.md) | Decided |
| [0011 The name is linux-pharo](0011-the-name-is-linux-pharo.md) | Decided |
| [0012 Build on Pharo 15; send upstream VM changes from Pharo 14](0012-build-on-pharo-15.md) | Decided |
| [0013 What spans repositories lives in the entry repository](0013-shared-tooling-lives-in-the-entry-repository.md) | Decided |
| [0014 Where heavy work runs](0014-where-heavy-work-runs.md) | Decided |
| [0015 arch/pharo starts from mainline, not from Linux/Wasm](0015-arch-pharo-starts-from-mainline.md) | Decided |
| [0016 The method file: final bytecode, the portable encoding always there](0016-the-method-file.md) | Working plan, built |
| [0017 Executables: the kernel asks the image to load them](0017-executables-are-loaded-by-the-image.md) | Proposed, built |
| [0018 fork without an MMU](0018-fork-without-an-mmu.md) | Replaced by 0025 |
| [0019 Memory access: the memory is the receiver's](0019-the-vm-knows-the-linear-memory.md) | Working plan, rewritten: no registration with the VM |
| [0020 A function stops at the instruction that cannot be translated; floating point waits](0020-stop-at-the-instruction-floating-point-waits.md) | Accepted |
| [0021 User programs as method files: the base is added where a variable is used](0021-programs-as-method-files.md) | Working plan, built |
| [0025 Every process has a memory of its own](0025-a-memory-of-its-own-for-every-process.md) | Working plan, built; replaces the plan of 0018 |
| [0027 One interface to many machines, and what it asks of the guest](0027-one-interface-to-many-machines.md) | Proposed, built |
| [0028 A thread is another instance of the program, in the same memory](0028-a-thread-is-another-instance.md) | Proposed, built |

## Not decided yet

These are choices about direction that are still open. Each will get a
record when it is made.

| Question | Options | Current recommendation | Needed by |
|---|---|---|---|
| The license of the Pharo side | MIT / GPL-2.0-only | MIT ([0008](0008-four-repositories.md)) | Repositories are created as MIT until decided |
| Whether to add an LLVM backend | No / a thin one on top of the translator | None yet ([0002](0002-llvm-backend-later.md)) | Can be asked now: the kernel runs |
| Whether to propose the port itself upstream (LKML) | No, it stays a fork / show it eventually | None yet. Repairs of the VM are sent to Pharo already ([list](../design/vm-changes.md#what-is-on-the-branch)) | Can be asked now: the kernel runs |
