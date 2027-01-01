# Changes to the VM

What the project adds to the Pharo VM so that it is a better machine for the
kernel, where in the VM each addition goes, how translated code copes with a
VM that lacks them, and how the fork stays close to upstream.

State: eleven commits are on the
[`linux-pharo` branch](https://github.com/linux-pharo/pharo-vm/tree/linux-pharo)
of the fork ([below](#what-is-on-the-branch)): higher limits and repairs. No
instruction has been added. Two changes to the JIT were built, measured and
not adopted: inline `+` between two variables
([experiment](../../experiments/jit-inline-add.md)) and memory access
compiled in place of the accessor sends
([experiment](../../experiments/jit-inline-memory-access.md)); what follows
from the second is [decision 0019](../decisions/0019-the-vm-knows-the-linear-memory.md):
the memory stays the receiver of the access, and the VM is not told which
object it is. What each change is expected to buy, and the
order of the work across the translator and the VM, is in
[performance.md](performance.md). Everything under "Proposed" is **not verified**. Statements
under "Verified" were read in the sources of
[pharo-project/pharo-vm](https://github.com/pharo-project/pharo-vm) on its
default branch `pharo-12` (classes are files in
[`smalltalksrc/VMMaker`](https://github.com/pharo-project/pharo-vm/tree/pharo-12/smalltalksrc/VMMaker)),
at commit `bba6d0e`.

Why the VM is changed at all:
[decision 0006](../decisions/0006-change-the-vm-too.md).

## What is on the branch

Upstream's `pharo-12` at `bba6d0e`, and these commits. `versions.lock` names
the last one, and the [releases](https://github.com/linux-pharo/pharo-vm/releases)
of the fork hold the VM built from it for x86_64 and arm64.

| Change | What it gives | Upstream |
|---|---|---|
| Compile methods with up to 255 literals | Large functions of the kernel are compiled; 60 is the limit of a released VM | [Issue 1275](https://github.com/pharo-project/pharo-vm/issues/1275) |
| Compile methods of up to 17,465 bytes of bytecode and 1 MB of machine code | The shell's loop 1.9 to 2.2 times faster | [1287](https://github.com/pharo-project/pharo-vm/pull/1287) |
| Remember the methods that cannot be compiled | They are not tried again at every call | [1286](https://github.com/pharo-project/pharo-vm/pull/1286) |
| `bitAnd:`, `bitOr:` and `bitXor:` use the interpreter's primitive when the JIT's fails | 64-bit masks are 7 to 16 times faster | [1278](https://github.com/pharo-project/pharo-vm/pull/1278) |
| `XorCwR` writes into the right register on arm64 | A send that meets many classes finds its method in the cache | [1288](https://github.com/pharo-project/pharo-vm/pull/1288) |
| A constant is not taken for an address | A number in a method no longer changes on arm64 | [1289](https://github.com/pharo-project/pharo-vm/pull/1289) |
| Up to 64 MB for machine code on 64 bits; the size is kept in a saved image; any size works, not only whole pages (three commits) | Room for programs as large as a C compiler | Not sent yet |
| Generating the sources does not stop at a question | The VM can be built without a person | [1276](https://github.com/pharo-project/pharo-vm/pull/1276) |
| The core library and the plugins are found next to the program | The VM starts from any directory | [1277](https://github.com/pharo-project/pharo-vm/pull/1277) |

The pull requests are open (2027-01-02). Upstream's `VMMakerTests` and
`Slang-Tests` pass with all eleven commits on both machines, 9,842 tests. The
37,186 tests of the Pharo image give the same results as with the VM before,
except for one test of network connections that also fails now and then
without the change.

## Where something can be added

| Layer | What it is | JIT support | Code to touch | Suited to |
|---|---|---|---|---|
| Inlined-primitive sets | The form of Sista V1 bytecode 248 with the top bit of its second byte set: an operation in the middle of an expression, without a send. Two bits select a set | Has to be written | Interpreter: `StackInterpreter>>callPrimitiveBytecode`. JIT: `StackToRegisterMappingCogit>>genCallPrimitiveBytecode` | Arithmetic and memory access: operations of a few machine instructions |
| Numbered primitives | Attached to a method; costs one send | Exists when written | Tables in `StackInterpreter class>>initializePrimitiveTable` and `Cogit class>>initializePrimitiveTable`; bodies in `InterpreterPrimitives` or `StackInterpreterPrimitives`; JIT in the `CogObjectRepresentation` hierarchy | Operations where one send does not matter |
| External plugins | Named primitives, written in C by hand | None | Under `plugins/` | Devices: disk, terminal |
| The JIT's code for existing bytecodes | How a bytecode that already exists is compiled; its meaning does not change | Is the change | `StackToRegisterMappingCogit>>genSpecialSelectorArithmetic` and the bytecode table of the same class | Arithmetic between two variables, which is a send today |
| JIT limits | Constants fixed when the VM is built | Not applicable | `Cogit class>>initializeMiscConstants`, `CogMethod class>>initialize`; options are passed by `PharoVMMaker>>generate:memoryManager:compilerClass:` | The literal limit, the machine-code size limit |

Verified:

- When the second byte of bytecode 248 is 128 or more, the instruction is an
  inlined primitive, and `prim >> 13 bitAnd: 3` selects the set. Set 0 is
  Sista's, set 1 is reserved for Lowcode, sets 2 and 3 are unused
  (`StackInterpreter>>callPrimitiveBytecode`, and the class comment of
  Pharo's
  [`EncoderForSistaV1`](https://github.com/pharo-project/pharo/blob/Pharo14/src/Kernel-BytecodeEncoders/EncoderForSistaV1.class.st)).
- A released VM executes none of them. The interpreter accepts set 0 only
  when the build option `SistaVM` is on, and treats everything else as an
  unknown bytecode; the options passed by `PharoVMMaker` are empty by
  default, and the generated C of our build has `#define SistaVM 0`. The JIT
  answers `EncounteredUnknownBytecode` for every set: that is the last line
  of `StackToRegisterMappingCogit>>genCallPrimitiveBytecode`.
- The table of numbered primitives ends at 660
  (`MaxPrimitiveIndex := 660`; 660 itself always fails).

- The JIT compiles `+`, `-`, `bitAnd:` and `bitOr:` inline only when one
  operand is a constant SmallInteger; between two variables it emits a send
  (`StackToRegisterMappingCogit>>genSpecialSelectorArithmetic`: `(argIsInt
  or: [rcvrIsInt]) ifFalse: [^self genSpecialSelectorSend]`). `*`, `/`,
  `\\`, `bitShift:` and `//` are always sends (the bytecode table of the
  same class). `bitXor:` has no special bytecode. The machine code of a
  translated method shows the same
  ([measurements](../measurements.md#the-jits-machine-code)).

Proposed: the inlined-primitive layer carries the work.

- Arithmetic in the JIT's code for existing bytecodes was the first idea:
  sends are 60% of the time of a 32-bit loop, and in a model, inline
  arithmetic that keeps its checks is as fast as new instructions without
  checks ([performance.md](performance.md#steps)). A VM changed for `+`
  was then measured and gained nothing on the translated loop, so this is
  not taken ([experiment](../../experiments/jit-inline-add.md)).
- Memory access was tried in the same layer, as the accessor sends
  compiled in place, and gains a fifth
  ([experiment](../../experiments/jit-inline-memory-access.md)). One
  memory registered with the VM was tried as well and given up, as every
  process has a memory of its own
  ([decision 0019](../decisions/0019-the-vm-knows-the-linear-memory.md)).
- What has a new meaning goes into the inlined-primitive layer: memory
  access without a send, a multiplication that never produces a large
  integer, 64-bit values as two halves. Take the unused set 2 as the
  instruction set for kernel C. It cannot collide with ordinary Pharo
  methods, and the JIT can emit a few machine instructions in the middle of
  an expression.

## Candidates

What is done is marked. The "today" column is measured
([measurements](../measurements.md#where-the-time-goes)). The "expected
effect" column is not verified: where it cites a model, the machine code was
written in C and timed, which is not a changed VM
([performance.md](performance.md)).

| Candidate | Today | Layer | On a VM without it | Expected effect |
|---|---|---|---|---|
| Arithmetic between two variables | `+`, `-`, `bitAnd:`, `bitOr:` without a constant operand, and `*`, `bitShift:`, `bitXor:`, are sends: 1.7 to 2.7 ns each, against 0.7 ns for an inlined operation. They are 60% of the time of a 32-bit loop | The JIT's code for existing bytecodes | The same bytecode, compiled to sends | Model: the loop goes from 18 times the WebAssembly reference to 6 or 7 times, once the translator keeps values on the expression stack. Measured for `+` alone on a changed VM: nothing on the translated loop; not taken ([experiment](../../experiments/jit-inline-add.md)) |
| Linear memory access | A send and five checks (receiver immediate? index a SmallInteger? byte object? size, bounds): 4.4 ns for a load, 5.1 ns for a store | Inlined primitives | The `uint32AtOffset:` family of primitives | Model: a load under 1 ns. Kernel code is dense with loads and stores. Measured for a first form that adds no instruction and keeps every check: the accessor sends compiled in place take a load from 3.8 to 3.0 ns on a Neoverse-V1 ([experiment](../../experiments/jit-inline-memory-access.md)); a VM that knows one memory was measured and not taken ([decision 0019](../decisions/0019-the-vm-knows-the-linear-memory.md)) |
| 32-bit multiplication whose product needs more than 60 bits | The product becomes a large integer, 500 to 640 ns. Splitting into 16-bit halves in the translator costs about 14 ns | Inlined primitives | The split multiplication | From 14 ns to the cost of one inline operation. Small, once the translator splits |
| 64-bit arithmetic | Large integers beyond 2^60: 120 to 700 ns per operation, 2,365 ns for the test function `mul64` | Inlined primitives: pairs of 32-bit halves plus a multiply-high | Large integers | Model: `mul64` at about 26 ns. How often kernel values exceed 2^60 is not known |
| The JIT's literal limit | 60 on a released VM; **done** on the branch: 255. A method beyond it is interpreted, [measured](../measurements.md#the-jit-literal-limit) at about five times slower on a simple loop | A limit constant | The interpreter | Measured for the loop: the slowdown is gone up to 255 literals. No method of the kernel has more |
| The JIT's size limits | Were 2,173 bytes of bytecode and 65,535 of machine code; **done** on the branch: 17,465 and 1 MB | The width of two fields, and a VMMaker option. A table of the methods that were refused, so that each is refused once | The interpreter | [Measured](../measurements.md#big-methods-compiled-by-the-jit): the shell loop 1.9 to 2.2 times faster, `grep` 3.3 to 5.8 times, with 8 MB for machine code |
| The size of the code zone | 1.25 MB by default on arm64, 1.4 on x86-64, 64 MB at most on 64 bits and 16 MB on 32; **done** on the branch (16 MB before) | An option when the VM starts: the scripts that run a kernel pass `--codeSize=16m` | 16 MB at most. A larger `--codeSize` is cut without a word | Larger is not always better: with a full zone of 64 MB, installing a method takes longer. [Measured](../measurements.md#the-sizes-of-the-vm-and-the-kernel) |
| An interrupt entry | A high-priority process and a flag ([kernel-port.md](kernel-port.md#delivering-interrupts)) | A hook at the interpreter's event check that calls a fixed method | Poll the flag at fixed points | Not speed but shape: closer to a real machine's interrupt |
| Task switching | A semaphore round trip, about 0.5 microseconds | No change | | Small; boot does not switch often |
| The frame limit of 56 | Temporaries plus stack | No change; spill to a temp vector | | Not worth it: it reaches into the image's conventions and the size of contexts |

The limits are done. What comes next is open: a cheaper way to take the
memory and its size from the receiver
([decision 0019](../decisions/0019-the-vm-knows-the-linear-memory.md)), and
the 64-bit instructions with the multiplication. The reasons and the numbers
are in [performance.md](performance.md#steps).

## Proposed instruction set

Not verified; numbering inside set 2 is not assigned. Following the Sista
set, instruction numbers would be grouped in thousands by argument count.

| Instruction | Operands | Effect |
|---|---|---|
| Load 8, 16, 32 bits, unsigned and signed | address | Read linear memory at the address into a SmallInteger; jump to a failure path when out of range |
| Store 8, 16, 32 bits | address, value | Write to linear memory |
| Multiply 32 x 32, low half | two values | The low 32 bits of the product |
| Multiply 32 x 32, high half, unsigned and signed | two values | The high 32 bits; used for 64-bit multiplication and division by constants |
| Add, subtract, multiply, shift, compare, divide on 64-bit values | two values, each as a high and a low 32-bit half | The result as two halves. Whether one instruction pushes both halves or there is one instruction per half is not decided |
| Disable, enable, test interrupts | none | The machine's "interrupts enabled" state lives in a VM variable |

Wrapping to 32 bits and converting between signed and unsigned need no
instruction: they are `bitAnd:`, a comparison and a subtraction with
constants, which the JIT already compiles inline. Exclusive or is undecided:
`bitXor:` has no special bytecode, so compiling it inline means either that
the JIT recognizes the selector at an ordinary send, or that exclusive or
becomes an instruction of this set.

The load and store instructions were planned against one linear memory
registered with the VM. That plan is given up
([decision 0019](../decisions/0019-the-vm-knows-the-linear-memory.md)):
there are as many memories as processes and machines. An instruction would
take the memory from the running method's receiver, and its size from the
object.

64-bit values: the translator keeps them in one SmallInteger while they
fit, signed, so that small negative values fit too. Whether values that do
not fit become pairs of 32-bit halves everywhere, or only where the
translator can tell, will be measured. A raw 64-bit value cannot simply
be kept in a temporary, because the garbage collector scans frame slots and
expects tagged values.

## What the JIT needs

Verified:

- The JIT emits machine-independent instructions (`CogRTLOpcodes`), which a
  class per processor turns into machine code (`CogARMv8Compiler` for
  aarch64, `CogX64Compiler` for x86_64).
- Loads and stores with a base and an index register exist for 8, 32 and 64
  bits in both back ends (`MoveXbrRR`, `MoveRXbrR`, `MoveX32rRR`,
  `MoveRX32rR`, `MoveXwrRR`, `MoveRXwrR`). The 16-bit indexed forms
  (`MoveX16rRR`, `MoveRX16rR`) are declared but implemented by neither back
  end; the base-plus-offset forms (`MoveM16rR`, `MoveRM16r`) are implemented
  by both.
- `AndCqR` with a constant and three shifts by a constant exist in both.
  Sign and zero extension from 32 bits fall back to shifts when the processor
  class has no instruction (`Cogit>>SignExtend32R:R:`).
- Multiplication exists as `MulR:R:` with `JumpMultiplyOverflow:`, used by
  the SmallInteger multiplication primitive
  (`CogObjectRepresentation>>genPrimitiveMultiply`).
- A search of `CogRTLOpcodes` for a multiply-high instruction found none.
  The aarch64 back end has a processor-specific `SMULH`.
- The machine code of today's load primitives is generated by
  `CogObjectRepresentationForSpur>>genPrimitiveLoad:fromBytesWith:needsToTrap:`;
  the sequence of checks can be read there.

Proposed:

- The new instructions can probably be composed from existing
  machine-independent ones, without touching the processor classes. What is
  added is one generator method per instruction, called from
  `genCallPrimitiveBytecode`, and the same instruction in the interpreter.
- Multiply-high is the exception: it needs one addition to each processor
  class.
- Generators keep the expression stack in registers and emit a few
  instructions, in the way
  `StackToRegisterMappingCogit>>genSpecialSelectorArithmetic` does for `+`
  and `bitAnd:` when one operand is a constant.
- Arithmetic between two variables: the same method, extended to the case
  where neither operand is a constant. It tests the tags of both operands,
  does the operation with its overflow check, and falls back to the send it
  emits today when a test fails. `*` and `bitShift:` get the same treatment.
  The meaning of the bytecodes does not change, which is what makes the
  change usable upstream. Built for `+` and measured: not taken
  ([experiment](../../experiments/jit-inline-add.md)).
- Memory access without new instructions: `genSend:numArgs:` can compile
  the send of a `ByteArray` accessor as the access itself, with the send as
  the path for every other case. Built and measured
  ([experiment](../../experiments/jit-inline-memory-access.md)).

## Choosing the encoding

The kernel must run on a released VM too.

- The assembling stage of the translator has two encodings: one that uses
  the new instructions, and the one described in
  [translation.md](translation.md#lowering-to-sista-v1).
- When an image starts, it asks the VM whether it has the instructions (a VM
  parameter, or one primitive that always succeeds). If not, methods are
  created with the portable encoding.
- The choice cannot be left to run time: on a VM without the instructions, a
  method containing one stops with "unknown bytecode".

## Measuring the effect

- Per instruction: two methods assembled with `OCIRBuilder`, a loop that
  uses the instruction and one that does not, 100,000,000 iterations each on
  the same VM. The machine is shared, so take the minimum of five runs.
- Limit constants: a loop in a method with more than 60 literals, on the VM
  before and after.
- As a whole: the kernel's boot time ([plan.md](plan.md#what-to-measure))
  with each encoding.
- That nothing broke: upstream's tests (`VMMakerTests`) and starting a Pharo
  image.

## Keeping up with upstream

The rules are in
[decision 0007](../decisions/0007-pharo-vm-fork-rebased-branch.md). This
section is about why they fit this code base, and the procedure.

Verified about the upstream sources:

- They are Tonel files, one per class. Methods are ordered: class side
  first, then instance side, each sorted by selector; extension files
  (`*.extension.st`) sort all their methods by selector. Upstream checks the
  order in its tests
  ([scripts/checkTonelOrder.st](https://github.com/pharo-project/pharo-vm/blob/pharo-12/scripts/checkTonelOrder.st)).
- The large classes are files of several hundred kilobytes
  (`StackInterpreter`, `Cogit`, `SpurMemoryManager`).
- The primitive tables are single literal arrays inside one class-side
  method each, dense and ordered by number.
- The repository has 83 extension files. The C generator (Slang) collects
  every selector a class has (`CCodeGenerator>>addClass:`), so an extension
  method kept in another package becomes C as long as the package is loaded.
- The order of packages is in `BaselineOfVMMaker>>baseline:`.
- The default branch is `pharo-12`, and pull requests target it.

What conflicts, and how to stay out of it (not verified in practice yet):

| Likely conflict | Avoidance |
|---|---|
| Adding or changing methods in the large class files | One package of our own (working name `VMMaker-LinuxPharo`) with new classes and extension methods. Upstream files are not touched |
| The primitive table arrays and their end index | Do not add numbered primitives; use the inlined-primitive layer. If one is unavoidable, install it from a method of our own after the table is built |
| Class definitions (instance and class variable lists) | New VM variables go into a class of our own |
| A line inside an existing method (bytecode dispatch, build options, package list) | Add exactly one line that calls our code, in a commit of its own |

The procedure for catching up, meant to become one script:

| Step | Action | Passes when |
|---|---|---|
| Fetch | `git fetch upstream pharo-12` | The upstream head is known |
| Tag | `git tag linux-pharo-<date> linux-pharo`, on the tip before the rebase | The tag points at the old tip |
| Rebase | `git rebase upstream/pharo-12 linux-pharo` | No conflict; otherwise stop and report the commit |
| Check order | Run upstream's Tonel order check in the generator image | No violation |
| Build | See below | A VM is produced |
| Boot | Start a Pharo image with it and evaluate an expression | An answer comes back |
| Test | The tests of our package, and upstream's tests for what was touched | All pass |
| Measure | The per-instruction and limit measurements above | Not slower than last time |
| Record | Upstream head, branch head, checks passed, numbers | An entry in the [log](../log.md#pharo-vm) |

Some of the maintainer's own open pull requests upstream touch the same
areas (the checks in the byte-store primitives, a JIT primitive generator,
context primitives, Slang, the CMake files). Changes kept in our own package
do not conflict with them; the build files are the exception, so build
options are passed as arguments rather than edited in.

A change meant for upstream is prepared and checked with a Pharo 14 image,
because upstream's build generates the C code with one
([decision 0012](../decisions/0012-build-on-pharo-15.md)).

What this work finds that is useful upstream is sent there
([decision 0007](../decisions/0007-pharo-vm-fork-rebased-branch.md#open)).
What was sent from the branch is [above](#what-is-on-the-branch). Also found:

- The download for the generator VM on Linux aarch64 is missing (below).
  This is already reported upstream as
  [issue 1094](https://github.com/pharo-project/pharo-vm/issues/1094), which
  is open; what can be added is that the generator image is now Pharo 14 and
  needs a newer VM than the one the issue names.
- Inline arithmetic between two variables (above) was built for `+` and
  measured on ordinary Pharo code as well; it gains too little to propose
  ([experiment](../../experiments/jit-inline-add.md)).
- The JIT's primitive for `uint16AtOffset:put:` (618) answers the receiver
  where the interpreter and the other accessors answer the value
  ([experiment](../../experiments/jit-inline-memory-access.md#answers)).
  Sent as [1282](https://github.com/pharo-project/pharo-vm/pull/1282).
- The JIT's literal limit can only be set when the VM is built. The VM has a
  variable for it (`maxLiteralCountForCompile` in `CoInterpreter`), but
  nothing outside the simulator sets it; a VM parameter would make it
  adjustable at run time
  ([issue 1275](https://github.com/pharo-project/pharo-vm/issues/1275)).
- Four more repairs: [1283](https://github.com/pharo-project/pharo-vm/pull/1283),
  [1284](https://github.com/pharo-project/pharo-vm/pull/1284),
  [1285](https://github.com/pharo-project/pharo-vm/pull/1285) and
  [1290](https://github.com/pharo-project/pharo-vm/pull/1290). And
  [1291](https://github.com/pharo-project/pharo-vm/pull/1291) lets GCC inline
  the VM's own functions; the VM of `versions.lock` does not have it.

## Building the VM

Verified on Linux aarch64, and recorded as it happened in the
[log](../log.md#pharo-vm).

Upstream builds in two steps: a Pharo image loads the VM's Smalltalk sources
and generates C (`cmake/vmmaker.cmake`), and the C is compiled. On Linux
aarch64 the documented build fails, because the VM it downloads to run the
generator is not on the server (HTTP 404), and the newest prebuilt VM that is
there, 10.2.1, is too old for the generator image, which needs 10.3.9 to
create UUIDs.

The workaround: provide the 10.2.1 VM and a prepared generator image, in
which `ByteArray>>generateUUIDInPlace` is replaced by a version that fills in
random bytes before the VM sources are loaded.

```sh
# SRC: a clone of pharo-vm; BUILD: an empty build directory;
# GENVM: the launcher of a prebuilt Pharo VM 10.2.1
cmake -S "$SRC" -B "$BUILD" -DCMAKE_BUILD_TYPE=Release \
  -DGENERATE_PHARO_VM="$GENVM" -DGENERATE_VMMAKER=OFF -DBUILD_BUNDLE=OFF \
  -DFEATURE_LIB_SDL2=OFF -DFEATURE_LIB_CAIRO=OFF -DFEATURE_LIB_FREETYPE2=OFF \
  -DFEATURE_LIB_GIT2=OFF -DFEATURE_LIB_ARCHIVE=OFF \
  -DFEATURE_PLUGIN_SSL=OFF -DFEATURE_PLUGIN_UUID=OFF
make -C "$BUILD" -j1
```

Notes:

- No root access or extra packages were needed beyond cmake, gcc and libffi.
- With `-DBUILD_BUNDLE=OFF` the built VM finds its plugins only when the
  `vm` directory of the build is on `LD_LIBRARY_PATH`.
- `make` regenerates the C when the generator image is newer than the
  generated files, for example after the image was saved. If the interpreter
  classes did not change, the generator then waits at a confirmation prompt
  that a headless image cannot answer. The `linux-pharo` branch has the fix.
  With upstream's sources, remove the `generated` directory of the build
  first. A second `make` on an untouched build does not regenerate.
- The VM built this way also starts the Pharo 15 images the project uses,
  the full one and the minimal one.
- A change to the VM lives on the Smalltalk side, in the generator image.
  Either load the sources into the image again or compile only the changed
  methods into it, then generate.
- On an idle machine, loading the sources takes about four minutes,
  generating the C five, compiling two.
- The replaced UUID method lives only in the generator image and is not part
  of the VM that is built.

## Not verified

- That the JIT can be brought to emit the machine code the model assumes for
  inline arithmetic, and what the extra inline code does to the size of
  compiled methods.
- Why the literal limit is 60, and what raising it does to the use of the
  code zone and to garbage collection times.
- Whether a fixed method can be called safely from the interpreter's event
  check (the interrupt entry).
- Whether the special objects array has a free slot, and whether using one
  affects the image format.
