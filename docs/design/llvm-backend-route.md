# The LLVM backend route

Add a target for the Pharo VM to LLVM and clang, so that
`clang --target=pharo` compiles for it. This is the only route on which
Pharo is a real compilation target; the others borrow an existing triple.

**No code of this route is written, and none will be until the kernel runs**
on the main route; the question is asked again then
([decision 0002](../decisions/0002-llvm-backend-later.md)). This page records
what was learned about the route so that the question can be answered
quickly. Statements with a link were read in the linked source. The rest is
design and not verified.

## What it would consist of

- A target `Pharo` in LLVM: a triple, the target description, the
  instruction description, instruction selection, the calling convention,
  the output.
- In clang: the type sizes of the target, the passing of arguments, and the
  driver.
- The output is not machine code. It is a file with, per function, a table
  of blocks and values. The Pharo tool assembles that into Sista V1 methods
  and lays out the globals, with the same back half that the IR route uses
  ([translation.md](translation.md#shape-of-the-tool)). The file would be of
  the same family as the method file ([images.md](images.md#the-method-file)).
- In the kernel: one line for `pharo` in the table of clang targets.

## Verified

The parts a backend needs:

- The guide to writing a backend lists: the target machine and its
  registration, register sets and classes, frame lowering, the instruction
  set (TableGen descriptions and `TargetInstrInfo`), instruction selection
  (SelectionDAG), calling conventions, the assembly printer, subtargets
  ([WritingAnLLVMBackend.md](https://github.com/llvm/llvm-project/blob/main/llvm/docs/WritingAnLLVMBackend.md),
  from its headings).
- Instruction selection has a legalization phase for types and operations
  the target lacks, with four actions the target chooses from: Promote,
  Expand, Custom, Legal (same guide).
- On the clang side, the wasm target consists of a description of type sizes
  ([Targets/WebAssembly.h](https://github.com/llvm/llvm-project/blob/main/clang/lib/Basic/Targets/WebAssembly.h)),
  argument passing
  ([CodeGen/Targets/WebAssembly.cpp](https://github.com/llvm/llvm-project/blob/main/clang/lib/CodeGen/Targets/WebAssembly.cpp))
  and the driver
  ([ToolChains/WebAssembly.cpp](https://github.com/llvm/llvm-project/blob/main/clang/lib/Driver/ToolChains/WebAssembly.cpp)).
  Triples are listed in
  [Triple.h](https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm/TargetParser/Triple.h).
- The directory of LLVM's wasm target holds more than 90 files. Its
  instruction lowering alone (`WebAssemblyISelLowering.cpp`) is over 160 KB.

What could serve as the base:

- The wasm backend is the model of a target without real registers. It
  keeps virtual registers, reduces their number by colouring
  ([WebAssemblyRegColoring.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Target/WebAssembly/WebAssemblyRegColoring.cpp))
  and turns what is left into locals
  ([WebAssemblyExplicitLocals.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Target/WebAssembly/WebAssemblyExplicitLocals.cpp)).
- For control flow it rewrites loops with several entries
  ([WebAssemblyFixIrreducibleControlFlow.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Target/WebAssembly/WebAssemblyFixIrreducibleControlFlow.cpp))
  and inserts nesting markers
  ([WebAssemblyCFGStackify.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Target/WebAssembly/WebAssemblyCFGStackify.cpp));
  computed jumps are expanded into branches first. The order of the passes
  is in
  [WebAssemblyTargetMachine.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Target/WebAssembly/WebAssemblyTargetMachine.cpp).
- Sista V1 jumps can express any control flow
  ([machine.md](machine.md#instructions)), so a Pharo target would not need
  those two control-flow passes.

Getting into upstream LLVM:

- A new target always enters as "experimental". The basic rules include an
  active maintainer and community, and documentation of the target or an
  available simulator
  ([DeveloperPolicy.md](https://github.com/llvm/llvm-project/blob/main/llvm/docs/DeveloperPolicy.md)).

## What the route would do better

Not verified.

| C feature | With a backend |
|---|---|
| 64-bit arithmetic | Declare 64-bit integers a type the target does not have, and LLVM splits them into 32-bit pairs that always fit SmallIntegers. Declare them legal, and it is the same as on the IR route |
| 32-bit multiplication | Declare "no multiply-high" and let LLVM build the split multiplication |
| phi, SSA values | LLVM removes phi nodes and assigns virtual registers; the colouring comes from the wasm backend |
| `goto`, loops, computed jumps | Emitted as blocks and branches, not nested |
| Function pointers, addresses of globals | Written out as places to patch, filled in by the Pharo tool at layout |
| Variable arguments, structs by value | Described on the clang side; copying wasm's rules puts them on the in-memory stack |
| Inline assembly | Rejected by the target |

## Stages, if it is ever started

| Stage | Work | Check |
|---|---|---|
| Build LLVM | Build LLVM and clang; measure the time and disk it takes | Unmodified LLVM builds and its tests pass |
| Copy the wasm target | Copy it, rename it to `Pharo`, add the triple | `--target=pharo` produces the same output as the wasm target |
| Change the output | Emit the table of blocks and values; remove the nesting passes | Small C functions become the same methods as on the IR route and pass the same checks |
| Choose the legalization | Switch the treatment of 64-bit values and multiplication by declaration; measure | A table of where this is faster and slower than the IR route |
| Build the kernel | Add the target to the kernel's table and build with it | The same boot log as the kernel from the IR route |

The first week would end after the second stage; building LLVM dominates it.

## Risks, and when to stop

- The largest risk is running out of time inside LLVM's plumbing: one target
  touches TableGen, instruction selection and clang, and weeks can pass
  before one function runs.
- A fork of LLVM and clang has to be carried and re-applied at every LLVM
  release. The conditions for upstreaming are hard to meet for a project of
  this size.
- Most of the content would be a copy of the wasm target. What is specific to
  Pharo is the choice of legalization and the output format.
- Stop if the "change the output" stage does not pass within two weeks of
  starting. The IR route stays intact, so what is lost is the triple's name
  and LLVM-side legalization.

## What would remain

A record of how a target is added to LLVM and how long it took; the table of
blocks and values as a file format; and a comparison of legalization choices
that tells whether the IR route should implement the same lowering itself.

## Not verified

- Whether a copy of the wasm target still works with the nesting passes
  removed.
- How long LLVM and clang take to build on the development machine, and how
  much disk.
- How a target behaves that declares 64-bit integers illegal; wasm has them,
  so it is no example.
- What a target needs in order to emit a format that is neither assembly nor
  an object file.
