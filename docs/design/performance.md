# Performance

Where the time goes in translated code today, what each planned change is
expected to buy, where the ceiling is, and in which order the work is done.

Every number on this page is one of three kinds, and says which:

- **Measured**: timed on the released VM, with translated methods or with
  methods written by hand. Commands and full tables are in
  [measurements](../measurements.md#where-the-time-goes).
- **Model**: timed, but on a model. The machine code that a changed JIT would
  emit was written in C and compiled with clang
  ([jit-model.c](../../experiments/jit-model/jit-model.c)). A model says
  what a shape of machine code costs on this processor. It does not say that
  the JIT can be brought to emit it.
- **Reasoning**: not timed.

## Real programs

Most of this page takes small loops apart. A loop shows what one operation
costs. It does not show how fast a program is. These are programs under the
kernel, measured on 2027-01-01 on rented machines with nothing else running,
with the VM and the sizes that `tools/boot/run.sh` uses
([measurements](../measurements.md#the-sizes-of-the-vm-and-the-kernel)):

| Program | arm64 | x86_64 |
|---|---|---|
| A shell loop, 10,000 rounds | 162 ms | 169 ms |
| `grep -c` in about 0.3 MB of text | 190 ms | 153 ms |
| `/bin/true`, started 100 times | 196 ms | 213 ms |
| TCP between two processes, 64 KB at a time | 226 MB/s | 207 MB/s |
| From the start to the shell's prompt, translating busybox on the way | 2,530 ms | 2,285 ms |
| TinyCC compiles Linux 2.4.26 | 28.1 and 28.9 s | 25.4 and 25.7 s |

Outside of Pharo, on the same machines, TinyCC took 3.0 to 3.1 s. It was 10
to 11 times slower inside
([measurements](../measurements.md#a-kernel-compiled-inside)); the VM and the
sizes used since then take 8 to 10% off its time. The other programs have not
been compared with native code on the same machine.

What made real programs faster so far. "2 times" means half the time:

| Change | Gain |
|---|---|
| The JIT compiles methods of up to 17,465 bytes of bytecode ([numbers](../measurements.md#big-methods-compiled-by-the-jit)) | The shell loop 1.9 to 2.2 times, `grep` 3.3 to 5.8 times |
| More room for machine code ([numbers](../measurements.md#room-for-machine-code)) | Starting a program 2.4 to 3.1 times, `ls /` 3.3 to 3.5 times |
| Shorter code from the translator ([numbers](../measurements.md#shorter-and-cheaper-code-from-the-translator)) | The shell loop 1.3 to 1.45 times |
| `memcpy`, `memmove` and `memset` in blocks ([numbers](../measurements.md#copying-in-blocks)) | Reading and writing files 1.8 to 2.6 times |
| Integers in the bytecode instead of the literals, in methods with too many ([numbers](../measurements.md#a-kernel-compiled-inside)) | TinyCC 2.2 to 2.8 times |
| A program that was started before is not read again ([numbers](../measurements.md#starting-a-program-again)) | `/bin/true` 4.4 to 6.5 times, `ls /` 2.9 to 3.6 times |
| A repair of sends that meet many classes, on arm64 ([numbers](../measurements.md#two-mistakes-of-the-vm-found-on-the-way)) | Translating the kernel 1.7 times |

## The loops

The rest of this page is from 2026-12-31, except where it says so. It was
measured on one shared machine (Linux aarch64, Neoverse-N1, 2 cores) with
other work running; figures move by 10 to 20% between runs. The translator
was llvm2pharo at commit `5dc5939`, the VM the prebuilt 10.2.1, and the test
functions are those of llvm2pharo's `tests/c/basics.c`. The reference is the
same C compiled to WebAssembly and called from node.

In short:

- A loop of 32-bit arithmetic ran 18 times slower than the WebAssembly
  reference on the development machine, and 14.6 times slower on a quiet
  machine with a newer processor. With the first two steps done it runs
  about 11 times slower on the quiet machine (measured). With arithmetic
  inlined by the JIT the floor would be about 6 to 7 times (model); that
  step was tried and is not taken.
- On the development machine 60% of that loop's time is sends; on the newer
  processor sends are cheap and the split is different
  ([below](#measured-again-on-a-quiet-machine)). Arithmetic between two
  variables is a send in the JIT's machine code; only arithmetic with a
  constant is inlined (measured, and read in the machine code).
- The worst slowness is not the average but cliffs: any operation that
  reaches a large integer costs 120 to 700 ns, against 1 to 3 ns otherwise. A
  negative `int` widened to 64 bits is enough: `struct_ptr` goes from 232 ns
  to between 16,200 and 20,800 ns per call when the balance is negative
  (measured).
- Two of the four steps need no VM change, and the first removes the cliffs
  on a released VM. Both are done: the function above now takes the same
  time with either sign, and the loop went from 4,950 to 5,050 ns to 4,000
  to 4,200 ns. Putting off the wrap, a part of the second step, is still
  open.
- The third step, arithmetic between two variables in the JIT, was measured
  on a changed VM and is not taken
  ([below](#measured-again-on-a-quiet-machine)).
- Compiling whole functions to native code would reach the reference's speed
  and is not planned: what would run then is no longer bytecode.

## Where the time goes today

### What the JIT inlines

Verified in the sources of pharo-vm (`pharo-12`, commit `bba6d0e`) and by
reading the machine code that the released VM produced for `mix_loop`
(llvm2pharo's `scripts/jit-code.sh` copies the VM's code zone to a file;
`objdump` disassembles it;
[what was found](../measurements.md#the-jits-machine-code)):

- `+`, `-`, `bitAnd:` and `bitOr:` are compiled inline only when one operand
  is a constant SmallInteger. Between two variables they are sends:
  `StackToRegisterMappingCogit>>genSpecialSelectorArithmetic` ends in
  `(argIsInt or: [rcvrIsInt]) ifFalse: [^self genSpecialSelectorSend]`.
- `*`, `/`, `\\`, `bitShift:` and `//` are always sends: the bytecode table
  of the same class maps them to `genSpecialSelectorSend`.
- `bitXor:` has no special bytecode at all. It is an ordinary send.
- The loop of `mix_loop`, which clang unrolled to two rounds of the C loop,
  contains 14 sends: 6 additions, 4 shifts, 2 multiplications, 2 exclusive
  ors. That is 7 sends per round.
- An inlined `bitAnd:` with a constant is five instructions, one of them the
  tag check. Every result is stored to its frame slot and loaded again by
  the next bytecode.

### What one operation costs

Measured, in small loops that differ in one operation; the cost is the
difference to the empty loop (2.0 ns per iteration).

| Operation | ns | In machine code |
|---|---|---|
| variable `+` constant; variable `bitAnd:` constant | 0.7 | Inline |
| variable `+` variable | about 2.0 | A send |
| `* 31` | 2.0 | A send |
| `bitShift: -7`, `bitShift: 3` | 2.4, 2.7 | A send |
| `bitXor:` | 1.7 | A send |
| Store to a temporary and load it again | 0.4 | |
| Store a comparison's result, then branch on it | 1.9 more than branching directly | |
| Send to self, one argument | 1.3 | |
| `perform:with:` | 3.5 | |
| Load 32 bits, store 32 bits (`uint32AtOffset:`) | 4.4, 5.1 | A send and a primitive |
| 64-bit multiplication, values beyond 2^60 | 220 to 250; with the wrap 440 to 570 | Large integers |
| `-1 + i` with -1 kept as 2^64 - 1, wrapped | 540 to 720 | Large integers |
| `-1 + i` with -1 kept as -1 | 0.7 | Inline |
| Shift right, exclusive or, on values beyond 2^60 | 120 to 250 | Large integers |
| 32 x 32 multiplication, product beyond 2^60 | 500 to 640 | Large integers |
| The same in 16-bit halves | 13 to 14 | Sends |

Replacing sends by inlined operations in the translator does not work
(measured): exclusive or as `(a bitOr: b) - (a bitAnd: b)` costs 3.4 ns
against 1.7 for the send, a left shift by 3 as three additions 6.1 against
2.7, `* 31` as five additions and a subtraction 12 against 2.0. Sends can
only be removed in the VM.

### One round of mix_loop

`mix_loop` takes 6,174 ns for 255 rounds, about 24 ns per round (measured).
The split is the count of operations in the machine code times the costs
above:

| Part | ns per round | Share | Kind |
|---|---|---|---|
| 7 sends: three additions, a multiplication, two shifts, an exclusive or | about 15 | 60% | Counted in the machine code, priced by the small loops |
| About 12 stores to temporaries with their reloads | about 4.5 | under 20% | The same |
| 5 to 6 wrap-arounds (`bitAnd: 16rFFFFFFFF`) | about 3.5 | 15% | Removing three of them by hand saved 1.75 ns per round |
| The loop's comparison and jump, and keeping the comparison's result in a temporary | about 2 | under 10% | Small loops |

Tag checks and overflow checks are inside the primitives the sends reach,
and one instruction of each inlined `bitAnd:`. They could not be timed apart
on the VM. In the model, machine code with the checks and without them runs
at the same speed.

### The other test functions

Measured, called with `perform:with:with:` (an empty method called that way
costs 6 ns, which is included). The WebAssembly column includes the call from
JavaScript, about 15 ns, so for the small functions the bodies differ by
more than the columns show.

| Function | Translated | WebAssembly in node |
|---|---|---|
| `mix_loop`, 255 rounds | 6,174 ns | 343 ns |
| `mix_loop`, 0 rounds | 27 ns | 15 ns |
| `struct_ptr`, balance 1000 | 232 to 265 ns | 30 to 44 ns |
| `struct_ptr`, balance -1000 | 16,200 to 20,800 ns | not measured |
| `func_ptr` | 109 ns | 16 to 20 ns |
| `mul64`, small values | 48 ns | 31 ns |
| `mul64`, values beyond 2^60 | 2,365 ns | 17 to 50 ns |

- `struct_ptr` makes 20 memory accesses, about 95 ns of its 232 to 265 at
  the cost per access above. The rest was not split further.
- `mul64` with large values is large-integer arithmetic throughout.
- A later version of the translator (commit `b774875`, on Pharo 15) gave the
  same picture in two runs: 233 and 269 ns for `struct_ptr` with the
  positive balance, 10,800 and 11,800 ns with the negative one.

## The cliffs

A value that leaves the SmallInteger range (61 bits, signed) becomes a heap
object, and every operation on it costs 120 to 700 ns. Three ordinary things
in C get there (measured):

| What the C does | Why it leaves the range | Cost |
|---|---|---|
| A negative 32-bit value is widened to 64 bits | 64-bit values are kept unsigned, so -1 is 2^64 - 1 | `struct_ptr`: 232 ns with a positive balance, 16,200 to 20,800 ns with a negative one |
| Two 32-bit values are multiplied and the product needs more than 60 bits (hashing) | The product is computed before it is wrapped | About 500 ns per multiplication |
| 64-bit values really are beyond 2^60 | | `mul64`: 2,365 ns |

The first two are properties of the translation and go away in the
translator: 64-bit values kept signed stay small while their magnitude is
small, and a multiplication that can overflow is done in 16-bit halves. The
third needs the VM.

## Steps

In the order they are done. `mix_loop` is 255 rounds; the reference takes
343 ns.

| Step | Where | `mix_loop` | Other effects | Kind |
|---|---|---|---|---|
| Today | | 6,174 ns, 18 times the reference | | Measured |
| 1. Keep 64-bit values signed. Multiply in 16-bit halves when the product can exceed 60 bits. **Done** | Translator | Unchanged | Adding to a negative 64-bit value: about 600 ns to 0.7 ns. An overflowing 32-bit multiplication: 500 ns to 14 ns. `struct_ptr` with a negative balance should cost what it costs with a positive one | The single operations are measured; the whole function is reasoning |
| 2. Leave values that are used once on the expression stack. Branch on a comparison without storing its result. **Done.** Wrap only where the range matters: open | Translator | By hand, on the development machine: 4,921 ns, 14 times. As translated, on the quiet machine: 4,000 to 4,200 ns, from 4,950 to 5,050 ns | Fewer temporaries, against the limit of 63. `struct_ptr` 237 to 240 ns, from 250 to 253 ns | Measured |
| 3. Compile arithmetic between two variables inline: `+`, `-`, `bitAnd:`, `bitOr:` without a constant operand, and `*`, `bitShift:`, `bitXor:`. **Not taken** | JIT | 1,900 to 2,400 ns after step 2, 6 to 7 times; 4,200 to 4,350 ns without step 2 | Every Pharo program gains, not only translated code | Model. A VM changed for `+` alone was measured and gained nothing on this loop |
| 4. Instructions for memory access, and for 64-bit values as pairs of 32-bit halves. Memory access against one registered memory: **not taken** ([0019](../decisions/0019-the-vm-knows-the-linear-memory.md)) | VM and translator | Unchanged | A load: 4.4 ns to under 1 ns. `mul64` with large values: 2,365 ns to about 26 ns. `struct_ptr`: about 100 ns | Model for the load and for `mul64`; reasoning for `struct_ptr` |

Notes on the steps:

- Step 2 hardly helps on the released VM by itself: keeping values on the
  stack changed nothing (5,358 and 5,367 ns), putting off the wrap gave the
  gain. It is done before step 3 because the model says that without sends,
  values on the stack are worth a factor of two. The suspected reason
  (reasoning): a value that goes through a frame slot waits for the store to
  be forwarded to the load, and a chain of such values is what the loop then
  waits for.
- Step 3 keeps the checks. In the model, inlined arithmetic with tag and
  overflow checks (1,900 to 2,400 ns) is as fast as instructions without
  checks (2,350 to 2,620 ns). So arithmetic would need no new instructions,
  and the change would be one that upstream can use: it changes how existing
  bytecodes are compiled, not what they mean. The model was not borne out on
  a changed VM, and the step is not taken
  ([below](#measured-again-on-a-quiet-machine)).
- Step 4 is what does need new instructions, because the meaning is new: a
  load without a send, a 32-bit multiplication that never produces a large
  integer, and arithmetic on a 64-bit value held as two halves.
  ([vm-changes.md](vm-changes.md#proposed-instruction-set).)

## Measured again on a quiet machine

Everything above was taken on the development machine, a Neoverse-N1 that
was busy. On 2027-01-01 the same script ran on a rented machine with nothing
else on it and a different processor, a Neoverse-V2
([measurements](../measurements.md#on-a-quiet-machine-with-another-processor)).
All of this section is measured, except where it says reasoning.

- **Step 1 is done** (llvm2pharo commit `7d18172`). `struct_ptr` takes 168
  to 170 ns with either balance; the cliff is gone.
- `mix_loop` as translated takes 5,364 to 5,393 ns against 368 ns for the
  reference on the same machine: 14.6 times.
- Step 2, written by hand: 4,372 to 4,432 ns with values on the expression
  stack, 4,103 to 4,189 ns with the wrap put off as well: 11.2 to 11.4 times
  the reference. On this processor keeping values on the stack helps by
  itself (from 5,583 to 5,678 ns); on the N1 it did not.
- **Step 2 is done, except for putting off the wrap** (llvm2pharo commit
  `af5c9c2`). A value used once, by an instruction of its own block, is
  computed where it is used and never gets a temporary, and a comparison
  used by a branch sits right before the jump. Before and after were
  measured in turn, minimum of five runs, two rounds: `mix_loop` takes
  4,000 to 4,200 ns, from 4,950 to 5,050 ns; `struct_ptr` 237 to 240 ns,
  from 250 to 253 ns; `func_ptr` and `mul64` did not change. The translator
  works from the loop as clang unrolled it, which is not the shape that was
  written by hand, so the two sets of numbers are not the same measurement;
  they agree on what the step is worth.
- A send costs far less here: 0.3 to 1.1 ns above the empty loop, against
  about 0.4 ns for an inlined operation, where the N1 showed 1.7 to 2.7 ns
  against 0.7. The split "60% sends" is a property of the N1. Reasoning:
  on the V2 the loop waits for the chain of values that pass through memory,
  at every store to a temporary and around every send, more than for the
  sends themselves.
- A trial VM that compiles `+` between two variables inline, and nothing
  else, shows no gain on `mix_loop`: 5,409 to 5,472 ns as translated against
  5,295 to 5,336 ns for the same VM without the change, and 4,053 to 4,068 ns
  against 4,184 to 4,361 ns in the shape of step 2. Reasoning: four of the
  seven sends of a round remain (`*`, the two shifts, `bitXor:`), and the
  chain is as slow as before while any of them remains. The check of step 3
  in [Order](#order-and-when-to-step-back), below 3,000 ns with `+` alone,
  is not met.
- **Step 3 is not taken.** On an idle machine the change gains a tenth on a
  loop that only adds and nothing on the translated loop, and additions of
  floats get a few percent slower. `*`, `bitShift:` and `bitXor:` would have
  to be inlined as well, and `bitXor:` is an ordinary send that the JIT's
  mechanism for arithmetic does not see. The patch is neither on the
  project's branch of the VM nor proposed upstream; the patch, the numbers
  and the reading are in
  [experiments/jit-inline-add.md](../../experiments/jit-inline-add.md).
  Arithmetic in translated code is left to the instructions of step 4.
- The model has not been run on the V2. On a Neoverse-V1 it gives what it
  gave on the N1 (2,319 to 2,356 ns for inline arithmetic with values on the
  stack).

## The ceiling

With the JIT in its present shape (only the expression stack in registers,
temporaries in the frame, every value tagged), a loop of 32-bit arithmetic
stops at about 2,000 ns for `mix_loop`: 6 times the reference, 3.7 times what
clang makes of the same C for this processor (510 to 570 ns). All of this is
the model, and it assumes the inlined arithmetic of step 3, which is not
taken; what the instructions of step 4 reach instead has not been measured.

| Shape of machine code | `mix_loop` | Kind |
|---|---|---|
| Arithmetic inlined, values on the expression stack | 1,900 to 2,600 ns | Model |
| Also the temporaries of a loop in registers, values still tagged | 2,000 to 2,300 ns | Model |
| Untagged values in registers: what clang emits | 510 to 570 ns | Measured, as native code |

What is left after step 3 is the tagging and untagging around every
operation, and loop-carried values that pass through the frame. Putting
temporaries into registers while values stay tagged gains nothing in the
model, and would mean rebuilding the JIT's register allocation; it is not
planned.

## Not taken: whole functions as native code

Going below the ceiling means untagged values in registers across a whole
function. That is an optimizing compiler, and the available one is LLVM:
either the VM gets an instruction that enters native code for a whole
function, or LLVM's output is placed in the VM's code zone.

It would bring `mix_loop` to within 1.5 to 1.7 times of the reference
(clang's native code, measured). It is not planned, because of what would be
lost:

- A translated function is bytecode today. The debugger steps through it,
  the image saves it, and a VM without our changes runs it, more slowly.
  Native code has none of the three: there is no bytecode to step through,
  machine code is not part of an image and would have to be produced again
  at every start or kept in a file next to the image, and it only runs on
  the processor it was made for.
- The result would be a loader for native code inside the VM. The project
  adds the Pharo VM to the kernel as an architecture
  ([README](../../README.md)); running the kernel as native code inside a
  host process is what User Mode Linux and LKL already do
  ([prior-art.md](prior-art.md)).

The steps above keep all three properties. Step 4 needs a VM that has the
instructions, and the translator keeps a second encoding for VMs that do not
([vm-changes.md](vm-changes.md#choosing-the-encoding)).

## What this means for booting

Booting is fast enough. From `start_kernel` to the search for an init takes
about 0.09 s, and the run image is at the shell's prompt 0.14 s after the
start of the VM on arm64 and 0.25 s on x86_64
([images.md](images.md#measured)).

Methods the JIT does not compile run in the interpreter, about five times
slower on a simple loop
([measurements](../measurements.md#the-jit-literal-limit)). With the
project's VM those are the ones with more than 17,465 bytes of bytecode: one
function of the kernel with networking, and two of TinyCC.

## Order, and when to step back

1. Translator: 64-bit values signed, overflowing multiplications split. The
   cliffs go away on a released VM. Check: `struct_ptr` with a negative
   balance costs what it costs with a positive one.
2. Translator: values on the expression stack, late wrap, comparison joined
   to its branch. Check: `mix_loop` at or below 5,000 ns. If the JIT refuses
   methods in this shape, the affected values go back into temporaries.
   Done but for the late wrap: 4,000 to 4,200 ns on the quiet machine. A
   function whose method does not fit its frame in this shape is compiled
   again with temporaries.
3. JIT: one operation first, `+` between two variables, measured on
   `mix_loop`. If steps 2 and 3 together do not bring it below 3,000 ns, the
   model was wrong about this JIT; arithmetic is then left alone and the
   work moves to step 4, whose gains do not rest on the model alone (a send
   and a large integer removed are measured costs). That is what happened:
   4,053 to 4,068 ns in the shape of step 2. Arithmetic in the JIT is left
   alone.
4. VM: a cheaper way to take the memory and its size from the receiver, and
   the 64-bit instructions. Which one comes first is open.

## Not verified

- Everything marked "model" is clang's code for a C rendering of the
  machine code, not the output of a JIT. The model of today's code matched
  the measured time within about 10%, but it assumes four sends per round
  and the real code has seven, so the agreement is partly luck.
- How the time of `struct_ptr` and `func_ptr` divides beyond the memory
  accesses.
- The share of kernel operations that reach large integers.
- The number of instructions a small kernel configuration executes until
  init.
- Reusing temporaries and pushing constants with a bytecode instead of a
  literal were not timed. Both matter for the method limits rather than for
  speed.
- What putting off the wrap is worth as translated. By hand it was about
  250 ns of `mix_loop` on the quiet machine.
