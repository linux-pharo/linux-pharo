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

## Not decided yet

These are choices about direction that are still open. Each will get a
record when it is made.

| Question | Options | Current recommendation | Needed by |
|---|---|---|---|
| The first goal | The end of the initcalls / a small init runs / a busybox shell | The shell: it is the result that explains itself, and `vfork` by copying a stack of contexts is where this machine can do what WebAssembly cannot | Before kernel-side work starts |
| The order of the VM additions | Memory access first / multiplication first / a limit constant first | A limit constant first, then memory access ([0006](0006-change-the-vm-too.md#open)) | Now |
| AI co-author lines on commits proposed to upstream pharo-vm | Carry the line / follow upstream's single-line style ([0007](0007-pharo-vm-fork-rebased-branch.md#open)) | Ask per pull request. Commits on the fork's branch carry the line | Each upstream pull request |
| How translated code reaches a run image that has no translator, when its encoding depends on the VM ([images](../design/images.md#the-method-file), [VM changes](../design/vm-changes.md#choosing-the-encoding)) | The method file carries both encodings / the file carries a form just above bytecode and the loader finishes it for the VM it runs on / one method file per kind of VM, chosen at build time | The loader finishes it: one file, and the loader already has to patch addresses. To be decided once the speed study shows how much the new instructions gain | Before the method file format is designed |
| The license of the Pharo side | MIT / GPL-2.0-only | MIT ([0008](0008-four-repositories.md)) | Repositories are created as MIT until decided |
| Whether to add an LLVM backend | No / a thin one on top of the translator | Ask again when the kernel runs ([0002](0002-llvm-backend-later.md)) | After the kernel runs |
| Whether to propose any of this upstream (LKML, Pharo) | No, it stays a fork / show it eventually | Ask again when the kernel runs | After the kernel runs |
