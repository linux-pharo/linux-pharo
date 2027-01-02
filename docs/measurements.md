# Measurements

Numbers measured so far, with how they were taken.

**Read them as rough guides.** Unless a section says otherwise, each number
is a single run on a small shared machine (Linux aarch64, Ubuntu, 2 cores)
while other work was running on it. They were taken to choose between
designs, not to be quoted or compared across machines. Anything that a
decision depends on will be measured again properly; what is still to be
measured is listed in [design/plan.md](design/plan.md#what-to-measure).

All of this is from 2026-12-31, except the sections that name another day.

## Setup

- Image: Pharo 14 (`Pharo-14.0.0+SNAPSHOT.build.831`, 64-bit), fetched with
  the script from <https://get.pharo.org/64/>.
- VM: the script's download does not work for Linux aarch64 (there is no
  "stable" archive for that platform), so the VM was taken by hand from
  <https://files.pharo.org/get-files/140/> (`pharo-vm-Linux-aarch64-latest.zip`).
  `Smalltalk vm version` reports `CoInterpreter`,
  `StackToRegisterMappingCogit`, v10.0.5, commit 2757766, dated 2023-05-05.
  This is what "the stock VM" means below.
- Expressions were evaluated with
  `./pharo-vm/pharo --headless Pharo.image eval "<expression>"`.
- clang, opt, llvm-link, wasm-ld and llvm-objdump are Ubuntu's LLVM 21.1.8;
  libLLVM is the shared library of the same package; node is v26.15.1.

## Facts read from the image

| Expression | Answer |
|---|---|
| `SmallInteger maxVal` | 1152921504606846975 (2^60 - 1) |
| `CompiledCode fullFrameSize`, `smallFrameSize` | 56, 16 |
| `(ByteArray>>#uint32AtOffset:) sourceCode` | contains `<primitive: 605>` |
| `(ExternalAddress>>#uint32AtOffset:) sourceCode` | contains `<primitive: 635>` |
| `(ByteArray new: 16) uint32AtOffset: 0 put: 16r100000000` | `PrimitiveFailed` |
| `(ByteArray new: 16) uint32AtOffset: -4`, `uint32AtOffset: 14` | `PrimitiveFailed`, both |
| `ByteArray new: 268435456`, then `pinInMemory` | Allocated in 299 ms; `isPinnedInMemory` is true |
| `Smalltalk vm processPreemptionYields` | true |
| `Processor activePriority`, `highestPriority` | 40, 80 |
| `Process includesSelector: #copyStack`, `#signalException:` | true, true |
| `Smalltalk globals includesKey: #Continuation` | true |
| `IRBuilder` | Renamed to `OCIRBuilder`; the old name prints a deprecation warning |

## A loop built from raw bytecode

A method was assembled with `OCIRBuilder` (`jumpBackTarget:`,
`jumpAheadTo:if:`, `jumpBackTo:`), equivalent to

```smalltalk
s := 0. i := 0.
[ i < n ] whileTrue: [ i := i + 1. s := (s + i) bitAnd: 16rFFFFFFFF ].
^ s
```

and called with `valueWithReceiver:arguments:` for n = 100,000,000.

- Result 987459712, equal to the value computed independently in Python.
- 536 ms, about 5.4 ns per iteration (two additions, one comparison, one
  mask, one backward jump).
- The method is 62 bytes with 3 literals. The constant 4294967295 became a
  literal.

## Operations inside a block loop

`[ 1 to: n do: [ ... ] ] timeToRun` with n = 50,000,000. The accumulator is a
variable outside the block, which makes this form slower than the method
above. The time of the empty loop is not subtracted.

| Body | ms | ns per iteration |
|---|---|---|
| empty | 102 | 2.0 |
| `x := x + (ba uint32AtOffset: (i bitAnd: 16rFFFFC))` | 530 | 10.6 |
| `ba uint32AtOffset: (i bitAnd: 16rFFFFC) put: i` | 473 | 9.5 |
| `x := x + (ea uint32AtOffset: ...)` (`ExternalAddress`) | 653 | 13.1 |
| `x := x + (ba at: ... + 1)` | 586 | 11.7 |
| `x := (x + i) bitAnd: 16rFFFFFFFF` | 1,678 | 33.6 |
| `y := (x * (i bitOr: 16r80000000)) bitAnd: 16rFFFFFFFF` (the product becomes a LargePositiveInteger) | 26,053 | 521 |
| `x := 3 zzFoo: x` (`zzFoo: a ^ a + 1`) | 864 | 17.3 |
| `x := 3 perform: #zzFoo: with: x` | 907 | 18.1 |
| `x := (tbl at: 1) value: x` (a block taken from a table) | 1,693 | 33.9 |

A caution about reading this table: the add-and-mask line costs 33 ns here
and about 5 ns for a whole iteration in the method of the previous section.
The suspected cause is the write to a variable outside the block. That
explanation has not been verified.

## Process switching

Two processes passing control back and forth through semaphores: 1,000,000
round trips in 509 ms, about 0.5 microseconds per round trip.

## A loop with two entry points

A method assembled with `OCIRBuilder` in which an odd argument jumps forward
into the middle of the loop (`#mid`) and an even argument enters at the head
(`#head`). The head adds 1 to `s`; from the middle on, `i` grows by 1 and `s`
by 2; while `i < n` control jumps back to the head. This is control flow
that cannot be written as nested loops without rewriting it.

- n = 10 gives 30, n = 11 gives 32, n = 100000001 gives 300000002, all equal
  to values worked out by hand.
- n = 100000001 took 347 ms, about 3.5 ns per iteration, which is the speed of
  JIT-compiled code, not of the interpreter.
- In the bytecode, `jumpTrue: 47` at offset 42 is the jump into the middle;
  `jumpFalse: 63` at 58 followed by `jumpTo: 43` at 59 (bytes `E1 FF ED EC`)
  is a conditional backward jump expressed as a conditional forward jump
  over an unconditional backward jump.

## The JIT literal limit

The method is the loop from "A loop built from raw bytecode", preceded by
pushes of extra literals that are stored and popped once, which only raises
the number of literals. 10,000,000 iterations; each figure is the minimum of
five runs. Two VMs were built from source and timed alternately, twice
(load average about 5):

- upstream: pharo-vm `pharo-12` at commit `bba6d0e`, where the JIT compiles
  methods with at most 60 literals;
- the same with the one commit of the
  [`linux-pharo` branch](https://github.com/linux-pharo/pharo-vm/tree/linux-pharo),
  which raises that limit to 255.

| Literals in the method | Upstream, ms (run 1, run 2) | Limit 255, ms (run 1, run 2) |
|---|---|---|
| 13 | 48, 48 | 47, 48 |
| 60 | 48, 49 | 47, 50 |
| 61 | 223, 227 | 48, 49 |
| 103 | 227, 219 | 48, 49 |
| 253 | 220, 221 | 47, 48 |
| 303 | 225, 270 | 224, 236 |

- On upstream, a method with more than 60 literals is not compiled and runs
  in the interpreter, about 4.6 times slower for this loop (4.8 ns per
  iteration against 22 ns).
- With the limit at 255, methods with up to 253 literals are compiled. The
  one with 303 is beyond the new limit and unchanged.
- The generated C of the two VMs differs in two lines: the constant and a
  comment that repeats it.
- The changed VM starts an image and evaluates `1000 factorial printString
  size` (2568) and a sum over `1 to: 100000` (5000050000) correctly.
  Upstream's test suite (`VMMakerTests`) was run later, with the other
  changes on top, and passes ([list](design/vm-changes.md#what-is-on-the-branch)).
- The released VM 10.0.5 showed the same step between 60 and 61 literals in
  an earlier run on a busier machine (248 ms and 763 ms).

## Image weight

Pharo 14 (build b821753851), Linux aarch64, headless, two runs each on a
busy machine.

| Image | Size | Classes | Methods | Start and evaluate one expression | Peak memory |
|---|---|---|---|---|---|
| Full image | 59.9 MB, plus 46 MB of sources | 11,026 | 127,035 | 3.50 to 4.37 s | 96 to 98 MB |
| Minimal image (`latest-minimal-64.zip` from <https://files.pharo.org/image/140/>, the stage that includes Metacello) | 8.4 MB | 1,112 | 18,910 | 0.17 to 0.36 s | 22 to 24 MB |

Present in the minimal image: OpalCompiler, `OCIRBuilder`, Metacello,
`EncoderForSistaV1`, `Process`, `Semaphore`, `Stdio`, `STONReader`. Absent:
UnifiedFFI (`FFIMethodRegistry`, `LibC`, `TFCalloutAPI`) and Iceberg. The
download directory offers only the Metacello stage and the full image;
earlier bootstrap stages are not published there.

## clang, WebAssembly and LLVM IR

The test source:

```c
struct node { int v; struct node *next; };
int sum(struct node *n){int s=0; while(n){s+=n->v; n=n->next;} return s;}
int (*fp)(struct node*) = sum;
int call(struct node *n){ return fp(n); }
unsigned long long mul(unsigned long long a, unsigned b){ return a*b; }
```

To WebAssembly, with unmodified tools:

```sh
clang --target=wasm32-unknown-unknown -O2 -nostdlib -c t.c -o t.o
wasm-ld --no-entry --export-all t.o -o t.wasm     # 760 bytes
llvm-objdump -d t.wasm
```

- `sum` is `block`, `loop`, `br_if`, `i32.load 0`, `i32.load 4`, `local.tee`.
- `call` is `i32.load 1024` followed by `call_indirect`.
- `mul` is `i64.extend_i32_u` and `i64.mul`.
- `node -e 'console.log(typeof WebAssembly)'` prints `object`.

To LLVM IR:

```sh
clang --target=wasm32-unknown-unknown -O2 -fno-strict-overflow -nostdlib -S -emit-llvm t.c -o t.ll
opt -passes=reg2mem -S t.ll
clang --target=wasm32-unknown-unknown -O2 -nostdlib -c -emit-llvm t.c -o t.bc
llvm-link t.bc -o all.bc
```

- The data layout is
  `e-m:e-p:32:32-p10:8:8-p20:8:8-i64:64-i128:128-n32:64-S128-ni:1:10:20`.
- `sum` has three blocks and three phi nodes, `load i32, ptr`,
  `getelementptr i8, ptr %5, i32 4`, and `add i32` without `nsw`.
- `call` is `load ptr, ptr @fp` followed by `tail call i32 %2(ptr %0)`.
- `mul` is `zext i32 to i64` and `mul i64`.
- `reg2mem` takes the phi nodes from 3 to 0, replacing them with `alloca`,
  `load` and `store`.
- The bitcode files are 3,492 and 3,524 bytes.

libLLVM from Pharo: a method compiled as

```smalltalk
zzTriple
	^ self ffiCall: #(String LLVMGetDefaultTargetTriple()) library: '/usr/lib/llvm-21/lib/libLLVM.so'
```

answered `'aarch64-unknown-linux-gnu'`. The same form for
`LLVMContextCreate` answered an address.

## First measurements of llvm2pharo

`scripts/measure.sh` of [llvm2pharo](https://github.com/linux-pharo/llvm2pharo)
at commit `5dc5939`, one run each, load average 2 to 3. Pharo 14, the
prebuilt VM 10.2.1, clang 21.1.8, libLLVM 22.1.2 as the reader. The
reference is the same C function as a WebAssembly export, called from a loop
in node.

| Function | Translated method, wrapping 64-bit results every time | Translated method, wrapping only when needed | WebAssembly in node |
|---|---|---|---|
| `mix_loop`, 255 rounds | 6,150 ns | 6,150 ns | 342 ns |
| `mix_loop`, 0 rounds | 66 ns | 67 ns | not measured |
| `struct_ptr` | 2,400 to 2,790 ns | 280 ns | 30 ns |
| `func_ptr` | 140 ns | 140 ns | 16 ns |
| `mul64`, small values | 495 to 588 ns | 70 ns | not measured |
| `mul64`, large values | 2,093 to 2,430 ns | 2,433 ns | 17 ns |

- One addition and one `bitAnd:`, on values that stay SmallIntegers: 2 to
  2.7 ns with the 32-bit mask, about 205 ns with the 64-bit mask (the mask
  itself is a LargePositiveInteger).
- Size of the translated methods (temporaries, literals, bytes of bytecode):
  `mix_loop` 43, 13, 306; `struct_ptr` 23, 23, 166; `account_apply` 21, 20,
  145; `func_ptr` 13, 10, 66; `mul64` 10, 6, 40.
- Checking: 4 functions with 1,000 inputs each (random values mixed with
  boundary values); every return value matched the reference. The contents
  of linear memory after the call were not compared.
- Loading three to five packages from Tonel, reading the bitcode,
  translating and running 20 tests takes about 2 to 4 seconds.
- The translated methods were called with `perform:withArguments:`, which
  costs about 50 ns by itself; the reference includes the call from
  JavaScript, about 15 ns. For the small functions both columns are mostly
  call cost. [Where the time goes](#where-the-time-goes) has the numbers
  without it.

## Where the time goes

Taken for [design/performance.md](design/performance.md), which says what
follows from these numbers. Unlike the sections above, every figure here is
the minimum of five runs, after two runs that let the JIT compile the
method. The machine is the same (Neoverse-N1, 2 cores) and was busy (load
average 4 to 6): single lines came out up to twice as high in a repeated
run, so differences below 20% mean nothing.

Setup: the prebuilt VM 10.2.1; llvm2pharo at commit `5dc5939` with a Pharo 14
image for the first column of each table, and at commit `b774875` with a
Pharo 15 image for the repeated runs.

### Single operations

`scripts/breakdown.sh` of llvm2pharo (from commit `088b515`). Each line is a
method of the form `i := 0. y := 1. [ i < n ] whileTrue: [ BODY i := i + 1 ]`
with n = 10,000,000 (200,000 for the large-integer bodies), compiled from
source. Nanoseconds per iteration, the loop included; subtract the empty
loop for the cost of the body.

| Body | ns per iteration | In the two repeated runs |
|---|---|---|
| empty | 2.03 | 2.05, 2.05 |
| `y := y + 3` | 2.70 | 2.74, 2.73 |
| `y := i bitAnd: 16rFFFF` | 2.72 | 2.87, 2.73 |
| `y := y + i bitAnd: 16rFFFFFFFF` | 4.72 | 4.92, 4.77 |
| `y := i * 31` | 4.05 | 4.13, 4.13 |
| `y := i bitShift: -7` | 4.39 | 4.80, 4.48 |
| `y := i bitShift: 3` | 4.71 | 5.08, 4.94 |
| `y := i // 128` | 4.78 | 4.87, 5.93 |
| `y := i bitXor: 12345` | 3.70 | 3.84, 3.79 |
| `y := (i bitOr: 12345) - (i bitAnd: 12345)` | 5.40 | 5.54, 5.45 |
| `y := i + i. y := y + y. y := y + y` | 8.09 | 9.10, 8.14 |
| the same with five additions, then `y := y - i` | 14.15 | 21.36, 14.53 |
| `y := i` | 2.02 | 4.39, 2.05 |
| `a := i. b := a. c := b. y := c` | 3.17 | 7.24, 3.30 |
| `i < 5 ifTrue: [ y := 1 ]` | 2.69 | 10.02, 2.80 |
| `a := i < 5. a ifTrue: [ y := 1 ]` | 4.59 | 25.37, 4.83 |
| `y := self id: i` (`id: x ^ x`) | 3.37 | 8.76, 4.59 |
| `y := self perform: #id: with: i` | 5.56 | 15.25, 7.70 |
| `y := memory uint8AtOffset: 16` | 6.41 | 6.82, 7.79 |
| `y := memory uint32AtOffset: 16` | 6.41 | 13.25, 8.17 |
| `y := memory uint64AtOffset: 16` | 7.09 | 14.59, 9.96 |
| `memory uint8AtOffset: 16 put: 7` | 7.08 | 7.31, 11.90 |
| `memory uint32AtOffset: 16 put: i` | 7.10 | 7.05, 8.93 |
| `y := (i + 16rF0000000) * 16r9E3779B1 bitAnd: 16rFFFFFFFF` | 500 | 546, 642 |
| the same kind of product in 16-bit halves (multiplier 40503) | 15.40 | 16.23, 15.54 |
| `y := -1 + i` | 2.70 | 2.73, 2.72 |
| `y := 16rFFFFFFFFFFFFFFFF + i bitAnd: 16rFFFFFFFFFFFFFFFF` | 605 | 717, 539 |
| `y := 16rFEDCBA9876543210 * 16r123456789ABCDEF7` | 246 | 220, 216 |
| the same, then `bitAnd: 16rFFFFFFFFFFFFFFFF` | 502 | 441, 572 |
| `y := 16rFEDCBA9876543210 bitShift: -3` | 150 | 250, 118 |
| `y := 16rFEDCBA9876543210 bitXor: 16r123456789ABCDEF7` | 208 | 160, 166 |

The outliers of the first repeated run (`y := i` at 4.39 and the eight lines
after it) fell into one stretch of that run and are the machine, not the
VM.

### The translated functions, and mix_loop by hand

The same script. The functions are called in a loop with
`perform:with:with:`; nanoseconds per call.

| Case | `5dc5939`, Pharo 14 | `b774875`, Pharo 15, two runs |
|---|---|---|
| An empty method, called with `perform:with:with:` | 6.3 | 6.4, 7.8 |
| An empty method, called with `perform:withArguments:` | 50 | 51, 51 |
| `mix_loop`, 255 rounds, as translated | 6,174 | 7,154, 6,209 |
| by hand: one temporary per value, a wrap after every operation | 5,358 | 5,636, 6,052 |
| by hand: values stay on the expression stack | 5,367 | 5,480, 6,067 |
| by hand: and the wrap put off to where it is needed | 4,921 | 4,724, 4,782 |
| by hand: and exclusive or without a send | 5,810 | 5,711, 5,788 |
| by hand: and multiplication and left shift as additions | 9,868 | 10,193, 9,403 |
| `mix_loop`, 0 rounds | 27 | 16, 34 |
| `struct_ptr(1000, 77, 513)` | 232 to 265 | 269, 233 |
| `struct_ptr(-1000, 77, 513)`, the balance passed as `16rFFFFFC18` | 16,200 to 20,800 | 10,788, 11,827 |
| `func_ptr` | 109 | 92, 89 |
| `mul64`, small values | 48 | 30, 29 |
| `mul64`, values beyond 2^60 | 2,365 | 2,426, 2,385 |

- The methods written by hand return what the translated method returns
  (105685052 for seed 12345 and 255 rounds).
- The numbers of "First measurements of llvm2pharo" above were taken with
  `perform:withArguments:` and are about 44 ns per call higher than these.

The reference again, with a loop in node around the WebAssembly export
(minimum of seven runs): `mix_loop` with 255 rounds 343 ns, with 0 rounds
14.9 ns, `struct_ptr` 44 ns, `func_ptr` 20 ns, `mul64` 31 ns with small
values and 50 ns with large ones. The 64-bit arguments were passed as
BigInt, which costs extra; a call with nothing to do costs about 15 ns.

### The JIT's machine code

`scripts/jit-code.sh` of llvm2pharo (from commit `088b515`) calls the
translated functions until they are compiled, then copies the executable
anonymous memory of the VM process to a file; a method is found in it by a
constant it uses and disassembled with
`objdump -D -b binary -m aarch64`. For `mix_loop` at commit `5dc5939`:

- The loop spans 0x320116620 to 0x320116b50: 333 words, of which 84 are
  literal data placed between the instructions.
- It contains 34 calls (`bl`). 17 go to one address and are the slow paths
  of inlined operations (taken when an operand is not a SmallInteger). 14
  are sends of arithmetic: 6 to one target (`+`), 4 to another
  (`bitShift:`), 2 each to two more (`*` and `bitXor:`). 3 go to other
  targets and were not identified.
- An inlined `bitAnd:` with a constant is `tst x23, #1; b.eq <slow path>;
  ldr x16, <literal>; ands x23, x23, x16; b <continue>`, followed by a store
  to the frame (`stur x23, [x29, #-N]`), and the next bytecode loads the
  slot again.
- A send is `ldur x3, ...; ldur x23, ...; ldr x22, <literal>; bl <target>`.

The targets were identified by the order of the operations in the bytecode,
not by reading the called code.

### Models of machine code that does not exist yet

[`experiments/jit-model/jit-model.c`](../experiments/jit-model/jit-model.c),
compiled with `clang -O2 -fno-strict-overflow` (clang 21.1.8). Each function
is a C rendering of the machine code a JIT could emit for `mix_loop`; the
file says how a frame slot, a register and a tag are rendered. Nanoseconds
for 255 rounds, minimum of five runs; the range is over four to five
invocations.

| Shape | ns | Times the reference (343 ns) |
|---|---|---|
| Today: inlined arithmetic with checks, four sends per round | 5,760 to 6,120 (one invocation gave 9,330) | 17 to 18 |
| Every arithmetic operation inline with its checks; one frame slot per value | 4,170 to 4,350 (one invocation gave 5,840) | 12 to 13 |
| Instructions without checks; one frame slot per value | 4,310 to 4,490 (one invocation gave 6,580) | 13 |
| Every arithmetic operation inline with its checks; values on the expression stack; late wrap | 1,920 to 2,430 | 6 to 7 |
| Instructions without checks; values on the expression stack | 2,430 to 2,620 | 7 to 8 |
| Instructions without checks; values on the expression stack; late wrap | 2,350 to 2,550 | 7 |
| The temporaries of the loop in registers too; values tagged | 1,980 to 2,270 | 6 to 7 |
| What clang makes of the C itself | 510 to 570 (one invocation gave 840) | 1.5 to 1.7 |

- The model of today's code assumes four sends per round. The real machine
  code has seven, so its agreement with the measured 5,358 to 6,174 ns does
  not confirm the model in detail.
- A read from linear memory, per read, above an empty loop of the same
  shape: about 2 ns as a call with five checks (the VM measures 4.4),
  0.1 to 0.2 ns as one bounds comparison and a load.
- `mul64` with 64-bit values held as two tagged 32-bit halves in frame
  slots: 25 to 26 ns. As native code: 2 ns.

### On a quiet machine, with another processor

2027-01-01, on a rented machine with nothing else running (load average
0.00): Linux aarch64, Neoverse-V2, 4 cores, Debian 13, clang 21.1.8, node
20.19.2. llvm2pharo at commit `d62026a`, which keeps 64-bit values signed;
Pharo 15 build 394; all 33 tests passed on this setup. `scripts/breakdown.sh`
was run twice with each of three VMs, one after the other:

- the project's release `linux-pharo-20270101-884efbe`;
- two builds from the VM work in progress, identical except for one change:
  in the second, `+` between two operands that are not constants is compiled
  inline, with tag and overflow checks, and falls back to the send.

`mix_loop`, 255 rounds, nanoseconds per call (two runs each). The reference
on the same machine: 368 ns, and 16 ns for 0 rounds.

| Shape | Release VM | Trial VM, before | Trial VM, `+` inline |
|---|---|---|---|
| As translated | 5,364, 5,393 | 5,336, 5,295 | 5,409, 5,472 |
| By hand: one temporary per value, a wrap after every operation | 5,678, 5,583 | 5,730, 5,652 | 5,679, 5,669 |
| By hand: values stay on the expression stack | 4,432, 4,372 | 4,719, 4,376 | 4,282, 4,394 |
| By hand: and the wrap put off to where it is needed | 4,103, 4,189 | 4,361, 4,184 | 4,068, 4,053 |
| By hand: and exclusive or without a send | 5,334, 5,299 | 5,227, 5,174 | 5,087, 5,185 |
| By hand: and multiplication and left shift as additions | 11,161, 11,153 | 11,164, 11,010 | 9,994, 10,141 |

The other functions, release VM, with the reference in the last column:

| Function | Translated, two runs | WebAssembly in node |
|---|---|---|
| `struct_ptr`, balance 1000 | 170, 168 | 39 |
| `struct_ptr`, balance -1000 | 170, 168 | 39 |
| `func_ptr` | 64, 62 | 31 |
| `mul64`, small values | 26, 26 | 22 |
| `mul64`, values beyond 2^60 | 3,844, 3,656 (trial VMs: 2,933 to 3,617) | 22 |

Single operations, release VM, nanoseconds per iteration with the loop
included (two runs). The empty loop itself came out at 2.23 or 2.65 from run
to run, so differences below 0.4 ns mean nothing here.

| Body | ns per iteration |
|---|---|
| empty | 2.23, 2.65 |
| `y := y + 3` | 2.60, 2.23 |
| `y := i bitAnd: 16rFFFF` | 2.60, 2.60 |
| `y := y + i bitAnd: 16rFFFFFFFF` | 2.70, 3.09 (trial VMs: 2.91, 3.34 before; 3.52, 3.23 with `+` inline) |
| `y := i * 31` | 3.37, 3.35 |
| `y := i bitShift: -7`, `y := i bitShift: 3` | 2.94, 3.12 and 2.60, 3.18 |
| `y := i // 128` | 3.22, 3.45 |
| `y := i bitXor: 12345` | 2.60, 2.56 |
| `a := i. b := a. c := b. y := c` | 2.69, 2.69 |
| `i < 5 ifTrue: [ y := 1 ]`; with the comparison stored first | 2.87, 2.85; 3.48, 2.70 |
| `y := self id: i`; `y := self perform: #id: with: i` | 2.60, 2.61; 3.62, 3.65 |
| `y := memory uint32AtOffset: 16`; `memory uint32AtOffset: 16 put: i` | 3.92, 3.92; 5.92, 5.74 |
| 32 x 32 multiplication, product beyond 2^60; in 16-bit halves | 235, 204; 9.7, 9.7 |
| `y := 16rFFFFFFFFFFFFFFFF + i bitAnd: 16rFFFFFFFFFFFFFFFF` | 282, 278 |
| 64-bit multiplication beyond 2^60; with the wrap | 132, 131; 239, 238 |
| Shift right, exclusive or, beyond 2^60 | 75, 75; 74, 74 |

The model (`jit-model.c`) was run three times on another rented machine,
which turned out to be a Neoverse-V1, so its figures are not from the same
processor as the table above: native 571 ns, today 5,674 to 5,679, checked
inline with slots 4,820 to 4,866, checked inline with values on the stack
and late wrap 2,319 to 2,356, instructions without checks with values on
the stack 2,741, register temporaries 2,252; `mul64` as pairs 17.8 ns,
native 2.5 ns.

## The machine under the small kernel

2027-01-01, on a rented machine with nothing else running: Linux aarch64, 4
cores, Debian 13, the project's VM release `linux-pharo-20270101-884efbe`
(CoInterpreter, heartbeat every 2 ms), Pharo 15 build 394. One run of
[`checks/small-kernel/measure.sh`](../checks/small-kernel/measure.sh): the
small kernel of [checks/small-kernel](../checks/small-kernel) on `LPMachine`
([src/LinuxPharo-Machine](../src/LinuxPharo-Machine)). They were taken to
choose how `arch/pharo` asks the image for tasks, interrupts and time.

Tasks:

| | ns |
|---|---|
| One switch between two processes through semaphores, nothing else | 123 |
| The same with `resume` and `suspend` | 122 |
| One switch through `schedule()` of the small kernel | 520 |
| One process that swaps chains of contexts instead (not taken) | 1,638 |

Interrupts, with the flag that enables them kept in the image (a receiver
variable) and kept in the kernel's memory. The empty loop is 7.5 ns a round
and is included:

| | Flag in the image | Flag in memory |
|---|---|---|
| Save and restore the flag, interrupts disabled | 7.8 ns | 7.8 ns |
| Save and restore the flag, interrupts enabled (looks for pending ones) | 7.7 ns | 9.6 ns |
| Disable, raise, enable, run an empty handler | 120 ns | 366 ns |

Kept in the image, the flag costs no more than a variable in memory, and
how an interrupt is delivered can change without compiling the kernel
again. That is what `arch/pharo` uses.

Time:

| | |
|---|---|
| Read the clock | 40 ns |
| Arm the timer for later than it is armed for | 44 ns |
| From raising an interrupt to its handler, idle kernel | median 1 µs, 99% 2 µs, max 13 µs |
| The same, kernel in a loop that enables interrupts each round | median 0 µs, max 2 µs |
| The same, kernel in a loop that only jumps back, `preemptive: true` | median 0 µs, max 3 µs |
| From the timer's deadline to its handler, a timer every 1 ms | median 1.6 ms, 90% 2.0 ms, max 2.1 to 2.6 ms |
| The same, a timer every 100 µs | median 2.1 ms, max 2.8 ms |

**The timer is late by up to one heartbeat of the VM.** A process that
waits on a `Delay` wakes only when the VM's heartbeat (2 ms, VM parameter
26) next looks at the time, whatever the delay was. It is the same for the
image alone, without `LPMachine`: `Delay forMilliseconds: 10`, 500 times,
took 8.3 seconds instead of 5. Time itself does not drift, because the
kernel reads the clock directly; a tick only arrives late. This is why
`arch/pharo` is to run with `HZ=100` and without a periodic tick while
idle.

CPU time of the VM process, all its threads, from `/proc/self/stat`. The
rented machine runs a sandbox (gVisor), which charges the VM's heartbeat
thread, awake every 2 ms, anything from 0 to 200 ms in two seconds for an
image that only waits; on a Linux kernel that thread takes 2 ms in two
seconds, and the whole of an idle image about 10 ms. So the first row is
mostly the sandbox's account of the heartbeat, and the rows have not been
measured on a Linux kernel:

| | CPU used | In |
|---|---|---|
| The image alone, doing nothing | 320 ms | 5 s |
| The image alone, `Delay forMilliseconds: 10`, 500 times | 1,250 ms | 8.3 s |
| Three tasks of the small kernel that wake every 100 ms | 160 ms | 5 s |
| The same, every 10 ms | 1,740 ms | 5 s |
| The same, every 1 ms | 13,530 ms | 10.8 s |

A kernel that sleeps for 100 ms at a time uses no more than the image does
alone. Short sleeps are expensive: at 1 ms the VM uses more than one core. A reading of the
VM's source that has not been checked by measurement:
`ioRelinquishProcessorForMicroseconds` in `heartbeat.c` decides how long to
sleep from a clock that only the heartbeat advances, and once the deadline
has passed by that clock it returns at once until the heartbeat delivers
the signal.

## The kernel in the run image

2027-01-01, on a rented machine with nothing else running: Linux aarch64, 4
cores, Debian, clang 21.1.8, the project's VM release
`linux-pharo-20270101-884efbe`, Pharo 15 build 394. The kernel is `linux`
at `1636b6985` (6,242 functions, built in 94 s), translated by llvm2pharo
at `ce38c01`. It boots to the search for an init and ends in a panic. What
the numbers mean for the two images is in
[design/images.md](design/images.md#measured).

Each boot was started from a shell with its output in a pipe; the reader
noted the time since it started when each line arrived. Seconds:

| Boot | Command line | Translated | `calling start_kernel` | `Linux version` | `Run /sbin/init` | The error after the panic | Last line |
|---|---|---|---|---|---|---|---|
| Tool image | empty | 19.251 | 19.407 | 19.410 | 19.487 | 19.492 | 19.493 |
| Tool image | empty | 20.116 | 20.274 | 20.278 | 20.356 | 20.362 | 20.362 |
| Tool image | `console=pharo` | 21.043 | 21.199 | 21.202 | 21.281 | 21.286 | 21.287 |
| Tool image | `console=pharo` | 18.949 | 19.108 | 19.110 | 19.189 | 19.192 | 19.193 |
| Run image | empty | | 0.039 | 0.043 | 0.129 | 0.133 | 0.133 |
| Run image | empty | | 0.033 | 0.036 | 0.119 | 0.123 | 0.123 |
| Run image | empty | | 0.032 | 0.035 | 0.119 | 0.123 | 0.123 |
| Run image | `console=pharo` | | 0.033 | 0.036 | 0.119 | 0.123 | 0.124 |
| Run image | `console=pharo` | | 0.033 | 0.035 | 0.119 | 0.123 | 0.123 |
| Run image | `console=pharo` | | 0.036 | 0.039 | 0.127 | 0.131 | 0.132 |

For each command line the five consoles are the same 45 lines, leaving out
the tool image's line about translating.

Making the run image, three times: 151, 151 and 165 ms to load the loader's
two packages into the minimal image, 744, 849 and 949 ms to load the method
file, 1.20, 1.31 and 1.46 s for the whole command. Sizes in bytes: the
bitcode 2,517,044, the method file 2,527,992 (810,038 compressed with
`zstd -19`), the minimal image 8,896,608, the run image 13,410,648, the
tool image 64,350,424. Translating for the method file took 17.6 s and
18.4 s in two runs, writing it 148 and 164 ms.

The kernel that runs an init (`linux` at `6ee973586`, 6,878 functions,
built in 101 s; llvm2pharo at `1a1d59f`; an initramfs of 5,120 bytes with
the small init), measured the same way on a machine of the same kind:

| Boot | Command line | Translated | `calling start_kernel` | `Run /init` | `init: hello` | The error at the end | Last line |
|---|---|---|---|---|---|---|---|
| Tool image | empty | 20.487 | 20.662 | 20.750 | 20.771 | 20.775 | 20.775 |
| Tool image | empty | 19.900 | 20.070 | 20.174 | 20.195 | 20.199 | 20.200 |
| Tool image | `console=pharo` | 20.333 | 20.506 | 20.594 | 20.616 | 20.619 | 20.620 |
| Tool image | `console=pharo` | 20.011 | 20.184 | 20.275 | 20.295 | 20.299 | 20.299 |
| Run image | empty | | 0.051 | 0.139 | | 0.143 | 0.143 |
| Run image | empty | | 0.044 | 0.131 | | 0.134 | 0.134 |
| Run image | empty | | 0.044 | 0.132 | | 0.136 | 0.136 |
| Run image | `console=pharo` | | 0.043 | 0.132 | | 0.134 | 0.135 |
| Run image | `console=pharo` | | 0.044 | 0.133 | | 0.136 | 0.137 |
| Run image | `console=pharo` | | 0.043 | 0.131 | | 0.134 | 0.134 |

In the tool image the error at the end is the panic after the init has
exited; in the run image it is the failed loading of `/init`, which needs
the translator. Up to `Run /init as init process` all boots of one command
line print the same lines; the line `workingset: ...` stands before or
after its neighbour, differently from boot to boot. Sizes in bytes: the
bitcode 2,969,004, the method file 2,715,439 (866,030 compressed), the run
image 13,705,200. Translating 18.7 s, writing 151 ms, loading the method
file 1,138, 838 and 872 ms; `tools/boot/run-image.sh` 23.7 s in all.
`build.sh` found all eight expected lines, the small-kernel check passed
17 of 17 and the kernel-lib check 17,000 of 17,000 with these versions.

On the same machine, with the same versions as the first table:

- `build.sh` in its three steps: fetching 47 s, building 94 s, and a boot
  that contained every expected line.
- `checks/small-kernel/check.sh`: 17 of 17 tests, and both savings of the
  image, in 17 s. With the line removed from llvm2pharo that zeroes the
  memory before a restart, the restart test fails (`Got 21 instead of 20`)
  and the other 16 pass: the test does see memory outside the variables.
- `checks/kernel-lib/run.sh`: 17 functions, 17,000 of 17,000 calls answer
  like the reference.

## Programs as method files

2027-01-01, on two rented machines with 4 cores and nothing else running,
one arm64 and one x86_64, with the project's VM release
`linux-pharo-20270101-884efbe`, Pharo 15 build 394, and 8 MB for machine
code, as the boot scripts set it. What was built is in
[decisions/0021](decisions/0021-programs-as-method-files.md).

A kernel of 7,465 functions was booted with `console=pharo rdinit=/bin/sh`
and an initramfs that holds busybox 1.38.0 (668 functions; 445 kB of
bitcode, 369 kB as a method file) and a link for each of its commands. A
process in the image typed the same lines on the console and waited for the
prompt after each. Three forms of the same program, with the same kernel
and the same translator (llvm2pharo `7150e4e`):

- **Addresses in the methods**: the tool image with this repository at
  `fe95654`, one class for every address of the variables.
- **One class**: the tool image with this repository at `a398577`; the
  methods add the base, and busybox is translated from bitcode when the
  shell starts.
- **Method files**: the run image, Pharo's minimal image with the kernel and
  busybox loaded from method files.

Five starts of Pharo each, taking turns. Wall time in ms from typing the
line to the next prompt: the median, and in brackets the smallest and the
largest.

| arm64 | Addresses in the methods | One class | Method files |
|---|---|---|---|
| The boot, to the first prompt | 3,212 [3,062 to 3,342] | 3,183 [3,030 to 3,351] | 139 [137 to 142] |
| `ls /`, the first program the shell starts | 2,669 [2,641 to 2,817] | 10 [9 to 11] | 13 [8 to 13] |
| `ls /` again, 6 times | 8 [4 to 11] | 5 [3 to 12] | 4 [4 to 10] |
| `/bin/true` ten times in a loop of the shell, 6 times | 26 [22 to 2,880] | 22 [18 to 27] | 19 [16 to 23] |
| `cat` of four copies of busybox into a file, 3 times | 17 [14 to 2,917] | 16 [14 to 19] | 14 [12 to 17] |
| Two `ls -l` at once (`&`, then `wait`), twice | 4,333 [2,882 to 5,915] | 11 [9 to 12] | 9 [7 to 11] |
| Two `sleep 1` and an `ls /` at once | 2,967 [2,897 to 3,918] | 1,012 [1,011 to 1,018] | 1,015 [1,008 to 1,016] |

| x86_64 | Addresses in the methods | One class | Method files |
|---|---|---|---|
| The boot, to the first prompt | 2,661 [2,315 to 3,447] | 2,630 [2,173 to 3,298] | 251 [235 to 291] |
| `ls /`, the first program the shell starts | 2,115 [1,905 to 2,270] | 14 [12 to 18] | 17 [12 to 19] |
| `ls /` again, 6 times | 10 [6 to 16] | 8 [5 to 14] | 9 [4 to 14] |
| `/bin/true` ten times in a loop of the shell, 6 times | 37 [27 to 2,619] | 34 [28 to 46] | 29 [26 to 35] |
| `cat` of four copies of busybox into a file, 3 times | 31 [26 to 2,518] | 28 [22 to 34] | 25 [20 to 31] |
| Two `ls -l` at once (`&`, then `wait`), twice | 3,539 [2,382 to 5,388] | 14 [11 to 16] | 15 [12 to 18] |
| Two `sleep 1` and an `ls /` at once | 3,479 [2,586 to 3,683] | 1,019 [1,015 to 1,020] | 1,019 [1,011 to 1,020] |

The boots to the prompt in the tool image are 29 of each form, those of the
run image 5.

- **Translations.** One such session starts busybox 89 times. With addresses
  in the methods the image translated it 8 to 10 times in the sessions
  looked at, once for each address the kernel chose for its variables; the
  wide ranges in the first column are the lines that happened to meet a new
  address. With one class it is translated once, for 8 to 11 addresses, and
  that once is in the boot, which starts the shell. In the run image it is
  loaded once and never translated.
- **Two at once.** The two `ls -l /bin /dev` write to two files while the
  shell that started them lives: three processes of one class at three
  addresses. In every session the two files hold the same 742 bytes.
- **What the addition costs a shell.** A loop of the shell, 10,000 turns,
  that starts no program: 15 times in each of 24 further starts and 6 times
  in each of the 5 above, the order of the forms changing from turn to
  turn. Medians of all, and of the ratio of the two medians of one turn:

  | | Addresses in the methods | Base added | Ratio by turn, median [least to most] |
  |---|---|---|---|
  | arm64 | 245.2 ms | 245.9 ms | 1.003 [0.981 to 1.026] |
  | x86_64 | 461.1 ms | 460.3 ms | 1.000 [0.947 to 1.137] |

  That is nothing these machines can show. The state of this repository
  that runs method files was a third form in the same turns; it translates
  busybox the same way in the tool image, and differs from the second by as
  much (1.002 and 1.011). In the run image the loop took 254 ms on arm64
  (250 to 260, 5 starts) and 507 on x86_64 (440 to 576): a little more
  than in the tool image, for a reason that was not looked into.
- **The smallest loop that does nothing but name variables** does pay. A C
  function whose loop reads and writes two global arrays and reads a global
  at each of 2,000,000 turns took 73 to 74 ms on arm64 with the addresses
  in the methods and 79 ms with the base added (8% more), and 88 to 94 ms
  and 104 to 109 ms on x86_64 (about 18% more). The same kind of loop over
  local variables took the same time both ways.
- **The kernel is untouched.** Its method file, 2,937,250 bytes, is the same
  file byte for byte in all three forms, on each of the two machines.
- **Size of the code.** Counted when the base was added (llvm2pharo
  `16302c5`), two builds of busybox of 701 and 671 functions: 236,268 to
  238,975 and 220,625 to 222,988 bytes of bytecode, 1.1% more; 160 to 161
  and 148 to 149 methods with the large frame; no function that stopped
  fitting into a method.

On both machines, with the versions that `versions.lock` names: both boots,
`./build.sh boot` and `METHOD_FILES=1 ./build.sh boot`, printed all 24
expected lines; the tool's tests passed (71 of 71), and so did the
small-kernel check (33 of 33 tests and both savings) and the kernel-lib
check (18,000 of 18,000 calls, twice). The tool's tests run two machines of
one class in one memory with their variables at 64 KiB and at 288 KiB, for
every call of the reference, and the same through a method file of kind 1.

## Fork on a stand-in for the kernel

2027-01-01. [experiments/fork-copy](../experiments/fork-copy): a program
without a C library forks on `LPForkKernel`, a stand-in for the kernel
written in Smalltalk. The child gets a copy of the parent's chain of
contexts; the memory is copied once at `fork` and exchanged with a save
area whenever the other side runs
([decision 0018](decisions/0018-fork-without-an-mmu.md), option 3). They
were taken to see whether a copied chain runs and what a `fork` would
cost. No Linux is in them.

Taken on two rented machines with nothing else running (load 0.00 before
and after), 4 cores each: Linux aarch64 (Neoverse-V1) and Linux x86_64,
Debian, clang 21, the project's VM release `linux-pharo-20270101-884efbe`,
Pharo 15 build 394, llvm2pharo at `ce38c01`, this repository at `8276074`.
On each, once:

```sh
experiments/fork-copy/fresh-box.sh /path/to/llvm2pharo check
experiments/fork-copy/fresh-box.sh /path/to/llvm2pharo broken
experiments/fork-copy/fresh-box.sh /path/to/llvm2pharo jit
experiments/fork-copy/fresh-box.sh /path/to/llvm2pharo measure   # three times
```

**Whether it runs.** `check`: all 14 cases printed what
[`expected.txt`](../experiments/fork-copy/expected.txt) holds, on both
machines. Parent and child both return through 11, 101 and 1,001 calls,
through an `ensure:`, an `on:do:`, a block and a handler block, and by a
`longjmp`; what each case looks at is in the experiment's
[README](../experiments/fork-copy/README.md#what-is-checked). `broken`:
with the contexts copied and nothing else, four cases go wrong, and print
the same lines on both machines. `jit`: in the seven chains asked about,
every method had machine code except `_start` at the bottom and the
Smalltalk method of one test, and on x86_64 also `fork_side` in two of
them.

**Copying a chain of contexts.** `fork` in the middle of 11, 101 and 1,001
calls. "First" is the copy the `fork` used, which is the first look at
those frames; "again" is the least of 50 further copies of the same chain.
Each figure is the least of the three runs, in ms:

| Contexts | aarch64, first | aarch64, again | x86_64, first | x86_64, again |
|---|---|---|---|---|
| 16 | 0.08 | 0.06 | 0.07 | 0.05 |
| 106 | 0.42 | 0.39 | 0.34 | 0.32 |
| 1,006 | 3.7 | 3.6 | 3.2 | 3.0 |

That is 3 to 4 µs a context. Copying the contexts alone, without the
Arrays, blocks and exceptions they point to, takes an eighth to a fifth
less.

**Copying inside the kernel's memory.** One ByteArray of 80 MiB, two
ranges 32 MiB apart, every page touched before. The least of nine runs
(of three for the loops), then the least of the three runs of the script,
in µs:

| | 64 KiB | 1 MiB | 8 MiB | 16 MiB |
|---|---|---|---|---|
| aarch64: `replaceFrom:to:with:startingAt:` (primitive 105) | 29 | 463 | 3,729 | 7,460 |
| aarch64: `memcpy` of the C library, called through the FFI | 1 | 26 | 251 | 542 |
| aarch64: exchange two ranges by three copies with the primitive | 83 | 1,396 | 11,193 | 22,392 |
| aarch64: `copyFrom:to:` (a new ByteArray) | 32 | 515 | 4,138 | 8,273 |
| aarch64: translated C, `__builtin_memcpy` (becomes the primitive) | 29 | 464 | 3,729 | 7,458 |
| aarch64: translated C, a loop over 32-bit words | 276 | 4,430 | 35,482 | 71,045 |
| aarch64: translated C, a loop that exchanges 32-bit words | 420 | 6,757 | 54,216 | 108,162 |
| x86_64: the primitive | 39 | 428 | 3,218 | 6,438 |
| x86_64: `memcpy` of the C library | 2 | 36 | 317 | 585 |
| x86_64: exchange by three copies | 98 | 1,194 | 9,544 | 18,631 |
| x86_64: translated C, a loop over 32-bit words | 285 | 4,496 | 35,777 | 70,399 |

The primitive moves about 2.3 GB a second. It copies a byte array one
byte per round of a loop (`primitiveStringReplace` in the VM's source);
`memcpy` did the same copy 18 times faster on aarch64 and 12 times on
x86_64. A loop in translated C is ten times slower than the primitive.

**A switch between a parent and a child that both keep running.** After
the `fork` each side counts in its own memory and yields, 2,000 times
(500, 100 and 50 times for the larger sizes). The size is what a `fork`
copies: the program's variables, what it mapped and its stack. Time spent
exchanging, per switch, the least of six runs:

| Writable memory | aarch64 | x86_64 |
|---|---|---|
| 64 KiB | 0.088 ms | 0.075 ms |
| 1 MiB | 1.41 ms | 1.25 ms |
| 8 MiB | 11.3 ms | 10.5 ms |
| 16 MiB | 22.6 ms | 21.8 ms |

With the exchange turned off, the whole run of 4,000 switches took 2.9 ms
on aarch64, under 1 µs a switch. A switch here is the exchange and
nothing else.

**What a shell does for one command.** 200 times: `fork` from 30 calls
deep (35 contexts), the child exits where it would call `execve`, the
parent calls `wait4`. Per round, the least of six runs, in ms; in
brackets the part spent copying memory:

| Writable memory | aarch64, child runs first | aarch64, parent runs first | x86_64, child first | x86_64, parent first |
|---|---|---|---|---|
| 64 KiB | 0.24 (0.06) | 0.33 (0.15) | 0.21 (0.06) | 0.29 (0.13) |
| 1 MiB | 1.5 (1.0) | 2.9 (2.4) | 1.4 (0.9) | 2.7 (2.2) |
| 8 MiB | 12.3 (12.0) | 24.0 (23.7) | 12.1 (11.9) | 22.6 (22.4) |

With the child first a round is two copies of the memory: one at `fork`,
one to put the parent back. With the parent first it is two copies and an
exchange. The copy of the chain is 0.11 to 0.19 ms of each round. The
figures for 8 MiB are more than two plain copies would take (7.5 ms); the
rest was not looked into, and making a new ByteArray of that size for
every `fork` is the first suspect.

**Not measured.** Anything under the real kernel. The writable memory of
a real shell on this machine: neither busybox `ash` nor `bash` has been
built for it. A `fork` followed by an `execve`.

## A memory of its own for every process

2027-01-01. Every process gets a `ByteArray` to itself in place of a
range of the kernel's memory, and with it `fork`
([decision 0025](decisions/0025-a-memory-of-its-own-for-every-process.md)).
Measured twice: on the stand-in for the kernel, beside the form it
replaced, and under the real kernel, beside the kernel as it was.

Taken on two rented machines with nothing else running (load 0.00 before
and after), 4 cores each: Linux aarch64 (Neoverse-V1) and Linux x86_64,
Debian, clang 21, the project's VM release `linux-pharo-20270101-9164d9c`,
Pharo 15 build 394.

### On the stand-in

[experiments/fork-copy](../experiments/fork-copy) with `FORK_FORM=own`,
beside the same cases in the form of
[the section before](#fork-on-a-stand-in-for-the-kernel), taken again on
the same day. llvm2pharo at `4d9faa3`. On each machine:

```sh
experiments/fork-copy/fresh-box.sh /path/to/llvm2pharo check                    # and with FORK_FORM=own
experiments/fork-copy/fresh-box.sh /path/to/llvm2pharo measure                  # three times
FORK_FORM=own FORK_REUSE=1 experiments/fork-copy/fresh-box.sh /path/to/llvm2pharo measure   # three times
experiments/fork-copy/fresh-box.sh /path/to/llvm2pharo uaccess                  # three times
```

**Whether it runs.** `check` printed what `expected.txt` holds, and with
`FORK_FORM=own` what `expected-own.txt` holds, on both machines: the same
lines of the program in both forms, with other counts of copies and
exchanges.

**A switch, and a fork.** The least of three runs, in ms. "Exchange" is
copy at fork and exchange at the switch; "own" is a memory for every
process, where the memory of a child that ended is the next child's.

| | aarch64, exchange | aarch64, own | x86_64, exchange | x86_64, own |
|---|---|---|---|---|
| One switch between a parent and a child that both run, 64 KiB | 0.092 | 0.0004 | 0.079 | 0.0005 |
| The same, 1 MiB | 1.47 | 0.001 | 1.27 | 0.002 |
| The same, 8 MiB | 11.7 | not told apart | 11.6 | not told apart |
| The memory's part of a `fork`, child first, 64 KiB | 0.065 | 0.029 | 0.061 | 0.024 |
| The same, 1 MiB | 1.00 | 0.46 | 0.90 | 0.66 |
| The same, 8 MiB | 12.7 | 3.9 | 11.7 | 3.6 |
| `fork`, exit in the child, `wait4`, 30 calls deep, child first, 64 KiB | 0.28 | 0.20 | 0.22 | 0.17 |
| The same, 1 MiB | 1.57 | 0.63 | 1.41 | 0.81 |
| The same, 8 MiB | 13.0 | 4.1 | 11.9 | 3.8 |
| The same, parent first, 1 MiB | 2.99 | 0.64 | 2.62 | 0.81 |
| The same, parent first, 8 MiB | 24.4 | 4.2 | 27.1 | 3.7 |

A switch costs what it costs between two tasks that share their memory
(0.0005 ms); at 8 MiB the 200 switches of the run are not told apart from
its one fork, which copies into a new `ByteArray` there. A fork is one copy by the VM's primitive, which moves a
byte at a time; with `memcpy` it would be 0.03 ms for 1 MiB
([above](#fork-on-a-stand-in-for-the-kernel)).

**A fork that allocates.** The same `fork`, exit, `wait4` without
`FORK_REUSE`, where every child gets a new `ByteArray`:

| | aarch64 | x86_64 |
|---|---|---|
| 64 KiB | 0.19 ms | 0.19 ms |
| 1 MiB | 4.1 ms | 4.7 ms |
| 8 MiB | 49 ms | 54 ms |

Ten times the copy. A large `ByteArray` is new memory from the host each
time, and what ended children leave is freed only by a full garbage
collection. With `ByteArray>>copy` in place of a new `ByteArray` and a
block copy it was worse still: 5.6 ms for 1 MiB and 156 ms for 8 MiB on
aarch64. When the VM finds no free chunk of that size, primitive 148 fails
instead of asking for more memory, and `Object>>shallowCopy` then copies
one byte at a time in Smalltalk. Alone, the least of nine: a `copy` of
16 MiB took 234 ms where `copyFrom:to:` took 8.3 ms, and a `copy` of
8 MiB, which found a chunk, 0.42 ms.

**What the kernel pays to read and write user memory.**
[`uaccess.st`](../experiments/fork-copy/uaccess.st): 1,000,000 calls
(50,000 for a page), the least of five rounds and then of three runs, with
the time of a loop that computes the same addresses taken off.
Nanoseconds a call, for a program of 1 MiB; 64 KiB and 8 MiB gave the
same within 5 ns. "One memory" is what the kernel did: a load and a store
in place, the image's `memcpy`, a loop of translated C over words for a
string. "Own" is a call to the image for each.

| | aarch64, one memory | aarch64, own | x86_64, one memory | x86_64, own |
|---|---|---|---|---|
| A word read | 1 | 10 | 0 | 4 |
| A word written | 1 | 10 | 0 | 6 |
| 16 bytes read, written | 16, 16 | 18, 18 | 12, 12 | 17, 16 |
| 256 bytes read, written | 123, 123 | 126, 126 | 117, 114 | 118, 118 |
| 4,096 bytes read, written | 1,834, 1,851 | 1,860, 1,858 | 1,483, 1,491 | 1,470, 1,492 |
| A string of 24 characters read | 163 | 154 | 154 | 129 |

The loop that is taken off stores two numbers, which costs about what
the word in place costs, so "one memory" reads low for a word. The
difference between the columns is what counts: 4 to 9 ns for a word,
nothing for a block.

### Under the real kernel

Measured before the change was put on top of the network device and the
other work of that day; the numbers after that are
[below](#on-top-of-the-network-and-the-new-vm). The kernel with the change
(today `d9bd647`, and `9387e92` from the second round of the shell's loop
on), llvm2pharo with its part (today `74e9ca2`) and this
repository's change, against what `versions.lock` named before (kernel
`3a84591`, llvm2pharo `4d9faa3`, this repository at `4dbbfd2`); musl and
busybox are the same in both. On each machine the
script builds both kernels from nothing, boots both, and then times them
in turn.

**Whether it runs.** Before: `build.sh all` found its 24 lines. After:
`build.sh boot` and `METHOD_FILES=1 build.sh boot` found all lines of
[expected-lines.txt](../tools/boot/expected-lines.txt), on both machines,
38 then, the fourteen new ones of `fork.c` and `forks.sh` among them;
llvm2pharo's 72 tests and `checks/small-kernel/check.sh` passed. A 39th
line, `(cd /; pwd) | cat` in `ash`, was added afterwards and checked in
a boot on aarch64.

**What it costs the road that existed.** The first busybox (hush, built
for a kernel without an MMU, every child by `vfork`), the same file under
both kernels, started with `rdinit=/bin/sh`; lines typed at the prompt
and timed until the next prompt. Five boots of each kernel in turn, 8 MB
for machine code. The wall clock in ms, the middle value and in brackets
the least (the boot: of 5; the others: of 30, and of 15 for the last
row):

| | aarch64, before | aarch64, after | x86_64, before | x86_64, after |
|---|---|---|---|---|
| Boot to the prompt | 3,164 (3,086) | 3,123 (3,067) | 2,105 (2,067) | 2,142 (2,021) |
| `/bin/true` ten times | 21.6 (16.4) | 19.6 (15.9) | 24.0 (20.1) | 21.7 (18.2) |
| The shell's loop, 10,000 rounds | 136.5 (131.3) | 139.3 (135.9) | 189.3 (180.4) | 189.8 (179.4) |
| `ls /` | 6.6 (2.8) | 4.1 (3.1) | 7.1 (3.2) | 5.1 (3.0) |
| `cat` of a small file | 3.8 (2.4) | 3.7 (2.5) | 3.8 (2.5) | 3.8 (2.4) |
| `cat` of busybox four times into a file | 13.1 (10.2) | 14.2 (11.5) | 17.1 (14.1) | 17.2 (13.3) |

The line set beforehand was 3% for the boot, for `/bin/true` and for the
shell's loop. Starting a program became a tenth quicker. The loop's
middle value on aarch64 was 2.0% higher and its least 3.4% higher, so
the loop was timed again on two other machines of the same kind, nine
boots of each kernel in turn with 15 loops each, and with the old kernel
a second time from a copy of its image ("again"), to see what two runs
of the same thing differ by:

| The shell's loop, 135 times, ms | aarch64, middle | aarch64, least | x86_64, middle | x86_64, least |
|---|---|---|---|---|
| Before | 133.3 | 128.9 | 203.2 | 187.0 |
| Before, again | 134.4 | 127.4 | 203.0 | 188.7 |
| After | 135.0 | 129.0 | 208.5 | 186.5 |

| Boot to the prompt, 9 times, ms | aarch64, middle | aarch64, least | x86_64, middle | x86_64, least |
|---|---|---|---|---|
| Before | 3,139 | 3,038 | 2,334 | 2,203 |
| Before, again | 3,112 | 3,061 | 2,367 | 2,179 |
| After | 3,144 | 3,072 | 2,378 | 2,223 |

By the middle value the loop is 1.2% slower on aarch64 and 2.6% on
x86_64, where the same kernel twice differed by 0.8% and 0.1%; by the
least it is the same (+0.1%, -0.3%). The boot is within 2% either way.
All of it is inside the line; the loop may have become one to two percent
slower, and what would cost that was not looked for.

**What a child costs.**
[`spawn-cost.c`](../experiments/fork-copy/spawn-cost.c) under the new
kernel: a program that holds 0, 1 MiB or 8 MiB of written memory besides
its own starts `/bin/true` (busybox) or forks a child that exits, and
waits for it. Microseconds for one child, the least of 15, and of two
boots:

| | aarch64: 0 | 1 MiB | 8 MiB | x86_64: 0 | 1 MiB | 8 MiB |
|---|---|---|---|---|---|---|
| `vfork` and `execve` | 1,332 | 1,319 | 1,311 | 1,647 | 1,574 | 1,500 |
| `posix_spawn` | 1,381 | 1,362 | 1,354 | 1,585 | 1,610 | 1,617 |
| `fork` and `execve` | 1,439 | 1,897 | 5,196 | 1,651 | 1,965 | 4,820 |
| `fork`, and the child exits | 182 | 641 | 3,909 | 231 | 654 | 3,429 |

`vfork` and `posix_spawn` do not depend on the size of the program. A
`fork` adds its copy: 0.46 ms for each MiB on aarch64, as on the
stand-in. Starting the program costs 1.3 ms either way, so a `fork` that
is followed by `execve` doubles the cost of a child at about 2.5 MiB.
Who pays that: the C library's `posix_spawn`, `system` and `popen`, GNU
make and the driver of gcc start children without a copy (read in musl's
`src/process/posix_spawn.c`, make's `src/job.c`, libiberty's
`pex-unix.c`); shells call `fork`, and copy their own memory.

**The two shells.** Lines given to the second busybox's `ash` with
`-c`, and the same work in the first busybox's hush, which starts a copy
of itself by `vfork` and `execve` where `ash` forks. CPU time of the VM's
thread in ms, which this machine gives in steps of 10, the least and the
middle of 8 (12 for the first row):

| | aarch64, `ash` | aarch64, hush | x86_64, `ash` | x86_64, hush |
|---|---|---|---|---|
| `/bin/true` ten times | 20, 20 | 10, 20 | 20, 20 | 10, 20 |
| 200 subshells `( : )` | 100, 105 | | 100, 100 | |
| 50 times `echo x \| cat > /dev/null` | 110, 120 | 170, 175 | 120, 130 | 180, 190 |
| 50 times `v=$(echo x)` | 30, 30 | 100, 100 | 30, 35 | 90, 105 |
| The loop of 10,000 rounds | 100, 110 | 120, 130 | 120, 130 | 160, 170 |

A subshell costs half a millisecond. Where hush has to start a program to
get a second process, `ash` is quicker by a third to two thirds.

**A process that finds no memory.** With a limit of 4 MiB for all
processes together (`LPKernelMachine>>userLimit:`), on both machines: a
program of 2 MiB still starts children by `vfork` and `posix_spawn`, its
`fork` answers `ENOMEM` three times of three, a program that allocates
8 MiB in pieces gets 2.9 MiB and then a null pointer, and the shell and
a subshell of `ash` run afterwards. The first attempt ended the shell
instead, which is how the mistake in releasing a task that was never
started was found.

**A process that grows.** `spawn-cost BYTES grow` allocates and writes
pieces of 64 KiB. After the process had once held as much in one piece
and freed it: 8 MiB in 116 ms and 32 MiB in 105 ms on aarch64, 156 and
144 ms on x86_64. Most of that is the new `ByteArray` that takes the
place of the memory when it is full, half as large again; the same cost
as a fork that allocates, above. Not measured: a process that grows from
small, and how often it is copied on the way.

### On top of the network and the new VM

The same comparison once more, for what was published: before is this
repository at `e6dd049` (kernel `687f044`, llvm2pharo `87030ca`), after is
the change on top of it (kernel `9387e92`, llvm2pharo `74e9ca2`). Both with
the VM `ad14801` and the sizes of `run.sh`: 16 MB for machine code, stack
pages of 8 KB, 64 MB of eden. The first busybox, the same file under both;
the wall clock in ms, the middle value and in brackets the least. "Again" is
the kernel of before a second time from a copy of its image.

| | Times | Before | Before, again | After | Change |
|---|---|---|---|---|---|
| aarch64, boot to the prompt | 13 | 1,719 (1,700) | 1,730 (1,682) | 1,719 (1,677) | 0.0% |
| aarch64, `/bin/true` ten times | 600 | 22.3 (18.2) | 21.9 (18.1) | 21.4 (17.5) | -3.9% |
| aarch64, the shell's loop | 159 | 123.6 (117.9) | 122.7 (117.4) | 123.8 (118.4) | +0.2% |
| aarch64, Linux 2.4.26 by TinyCC, s | 3 | 21.1 (21.1) | | 20.5 (20.5) | -3.0% |
| x86_64, boot to the prompt | 13 | 2,193 (2,098) | 2,213 (2,069) | 2,200 (2,029) | +0.4% |
| x86_64, `/bin/true` ten times | 600 | 24.3 (16.7) | 24.2 (17.2) | 23.2 (16.6) | -4.6% |
| x86_64, the shell's loop | 159 | 177.3 (163.2) | 176.6 (161.5) | 177.7 (166.6) | +0.2% |
| x86_64, Linux 2.4.26 by TinyCC, s | 3 | 28.3 (28.1) | | 26.7 (26.3) | -5.6% |

- **Nothing is slower by 3%**, and the shell's loop, which had been 1 to 3%
  slower, is not any more.
- **A program that reads much and grows does not pay.** TinyCC reads the
  sources of a kernel through `copy_to_user` and its memory grows from
  nothing. It became a little faster; why was not looked for.
- **Few samples mislead here.** With 24 samples `/bin/true` was 10.6%
  slower on aarch64 by the middle value, and the sixth series of every boot
  held a pause of some 10 ms. With 600 samples the collections of new
  objects are as many and as long with both kernels (one in a hundred
  starts, 12 ms), so where they fall is what had differed.

What ran on both machines: `build.sh boot` with all 39 lines, in the image
that translates and in the run image; the tests of llvm2pharo and of
`src/`; `checks/small-kernel` and `checks/kernel-lib`; both forms of
`experiments/fork-copy`; `tools/network/pair.sh`, `pingall.sh` and
`qemu.sh`; `tools/tinycc/build.sh`, with the same bytes.

### With an error that ends the process and not the machine

The same comparison for what made a wild pointer the program's own affair
([user-space.md](design/user-space.md#errors-in-a-programs-code)): before is
this repository at `e1267e3` (kernel `9387e92`), after is the change on top
of it (kernel `d7ac423`). The same VM, sizes and busybox as above, on rented
machines of four cores with nothing else running. Wall clock in ms, the
middle value and in brackets the least.

| | Times | Before | Before, again | After | Change |
|---|---|---|---|---|---|
| aarch64, boot to the prompt | 13 | 2,428 (2,362) | 2,439 (2,340) | 2,390 (2,347) | -1.6% |
| aarch64, the shell's loop | 159 | 163.7 (154.5) | 162.1 (156.1) | 165.0 (154.1) | +0.8% |
| aarch64, `/bin/true` ten times | 600 | 21.0 (17.7) | 20.8 (17.7) | 20.7 (17.5) | -1.3% |
| aarch64, Linux 2.4.26 by TinyCC, s | 10 | 27.3 (26.6) | | 27.3 (26.6) | +0.1% |
| x86_64, boot to the prompt | 13 | 2,054 (1,962) | 2,029 (1,938) | 2,063 (1,942) | +0.4% |
| x86_64, the shell's loop | 159 | 173.2 (159.9) | 171.7 (158.2) | 173.3 (162.3) | 0.0% |
| x86_64, `/bin/true` ten times | 1800 | 23.4 (17.3) | 24.1 (17.3) | 23.7 (17.2) | +1.0% |
| x86_64, Linux 2.4.26 by TinyCC, s | 10 | 26.2 (25.5) | | 26.3 (25.4) | +0.3% |

Nothing was expected: no load, store or call of a program does anything it did
not do before. What did change for a program that makes no mistake is one
comparison in every copy between the kernel and the program.

`/bin/true` on x86_64 was taken on three machines, 600 times each: +4.5%,
-0.7% and -0.6%. Within the first the series of one kernel lay up to a tenth
apart. Three builds by TinyCC had also shown +1.7% on aarch64, which ten did
not repeat.

The times are from the VM `ad14801`. What ran on both machines with the
change on top of `b3c3a14`, whose VM is `429f56d`:
`build.sh boot` with all 64 lines, in the image that translates and in the
run image; the 75 tests of llvm2pharo, the 50 of `src/` and the 8 of the
debugging tools; `checks/kernel-lib`; both forms of `experiments/fork-copy`;
`tools/network/pair.sh`, `pingall.sh` and `qemu.sh`;
`tools/tinycc/build.sh`, with the same bytes.

## Copying in blocks

2027-01-01. `memcpy`, `memmove` and `memset` of the kernel and of the C
library, before and after both left them to the machine
([kernel-port.md](design/kernel-port.md#copying-memory)). "C" is the
translated code of `lib/string.c`, one byte per round of a loop; the C
library's own versions, which move words where they can, were not timed
apart.

Taken on rented machines with 8 cores and nothing else running (load 0.00
before and after): Linux aarch64 (the calls on a Neoverse-V1, the commands
on a Neoverse-V2) and Linux x86_64 (AMD), Debian, clang 21, the VM and
llvm2pharo of `versions.lock`. Before: the kernel `00b4595db`, the C library
`8fef976e`. After: `3a845915c` and `0cb00dce`.

```sh
experiments/block-copy/run.sh calls MODULE.bc          # three times
experiments/block-copy/run.sh workload BUILD INITRD    # three times each, taking turns
COUNT=1 experiments/block-copy/run.sh workload BUILD INITRD
```

**One call, by length.** Nanoseconds for the call and the loop around it,
the least of some hundred short batches, then the least of three runs.
aarch64:

| Bytes | `memcpy`: C | machine | `memset` 0: C | machine | `memset` 255: C | machine | `memmove`: C | machine | `memmove` up by 1: C | machine |
|---|---|---|---|---|---|---|---|---|---|---|
| 0 | 7 | 5 | 6 | 5 | 6 | 5 | 10 | 5 | 10 | 5 |
| 1 | 24 | 16 | 19 | 17 | 19 | 19 | 32 | 17 | 32 | 18 |
| 2 | 36 | 16 | 28 | 17 | 28 | 26 | 45 | 18 | 45 | 49 |
| 4 | 61 | 17 | 44 | 18 | 43 | 38 | 62 | 18 | 62 | 51 |
| 8 | 89 | 18 | 62 | 19 | 62 | 66 | 105 | 20 | 105 | 55 |
| 12 | 139 | 20 | 93 | 21 | 94 | 102 | 154 | 22 | 154 | 58 |
| 16 | 173 | 22 | 114 | 22 | 114 | 109 | 194 | 24 | 198 | 62 |
| 24 | 251 | 25 | 172 | 25 | 171 | 132 | 285 | 27 | 285 | 69 |
| 32 | 329 | 29 | 226 | 29 | 228 | 136 | 366 | 30 | 366 | 76 |
| 64 | 639 | 43 | 436 | 43 | 436 | 169 | 715 | 45 | 714 | 105 |
| 128 | 1,260 | 71 | 857 | 217 | 863 | 216 | 1,405 | 73 | 1,406 | 159 |
| 512 | 4,960 | 240 | 3,380 | 420 | 3,340 | 420 | 5,540 | 240 | 5,540 | 520 |
| 4096 | 39,780 | 1,820 | 27,020 | 2,120 | 26,920 | 2,120 | 44,340 | 1,820 | 44,360 | 3,900 |
| 65536 | 636,000 | 29,000 | 432,000 | 29,000 | 434,000 | 29,000 | 708,000 | 29,000 | 708,000 | 60,000 |
| 1048576 | 10,197,000 | 463,000 | 6,946,000 | 464,000 | 6,937,000 | 464,000 | 11,356,000 | 463,000 | 11,351,000 | 978,000 |

x86_64:

| Bytes | `memcpy`: C | machine | `memset` 0: C | machine | `memset` 255: C | machine | `memmove`: C | machine | `memmove` up by 1: C | machine |
|---|---|---|---|---|---|---|---|---|---|---|
| 0 | 5 | 4 | 4 | 3 | 4 | 3 | 7 | 3 | 7 | 4 |
| 1 | 16 | 11 | 12 | 12 | 12 | 15 | 28 | 13 | 29 | 13 |
| 2 | 27 | 12 | 20 | 12 | 20 | 20 | 39 | 14 | 40 | 38 |
| 4 | 50 | 12 | 36 | 13 | 36 | 28 | 47 | 14 | 47 | 39 |
| 8 | 63 | 14 | 34 | 14 | 34 | 46 | 78 | 16 | 78 | 43 |
| 12 | 105 | 15 | 63 | 16 | 64 | 63 | 109 | 17 | 109 | 47 |
| 16 | 118 | 17 | 62 | 17 | 62 | 96 | 140 | 19 | 140 | 51 |
| 24 | 174 | 20 | 89 | 20 | 89 | 115 | 203 | 22 | 203 | 59 |
| 32 | 230 | 22 | 117 | 23 | 117 | 119 | 275 | 24 | 276 | 68 |
| 64 | 461 | 33 | 234 | 33 | 235 | 145 | 527 | 35 | 527 | 87 |
| 128 | 909 | 60 | 457 | 190 | 457 | 191 | 1,099 | 70 | 1,102 | 154 |
| 512 | 3,800 | 200 | 1,900 | 360 | 1,880 | 360 | 4,280 | 200 | 4,320 | 480 |
| 4096 | 31,240 | 1,700 | 15,240 | 1,760 | 15,000 | 1,740 | 34,580 | 1,820 | 34,420 | 3,940 |
| 65536 | 489,000 | 23,000 | 246,000 | 23,000 | 246,000 | 23,000 | 560,000 | 24,000 | 560,000 | 55,000 |
| 1048576 | 8,114,000 | 426,000 | 4,027,000 | 385,000 | 4,032,000 | 458,000 | 8,918,000 | 454,000 | 9,092,000 | 978,000 |

- A copy is never slower than the C loop from the first byte on, and a
  page is copied 18 to 22 times faster. A move of two bytes up by one is
  4 ns slower on aarch64, because the bytes are copied out first.
- Filling with zeros costs the same as the C loop for one byte and less
  from two bytes on.
- Filling with another value is slower for some lengths up to about 30
  bytes, by up to 8 ns on aarch64 and up to 34 ns on x86_64, where clang
  unrolls the C loop. It was left so, because of the next table.

**Which lengths are asked for.** Calls that reached the machine after the
change, aarch64, by length:

| | 0 | 1 | 2 to 16 | 17 to 64 | 65 to 1,024 | more | Bytes |
|---|---|---|---|---|---|---|---|
| Boot to the prompt, `memcpy` | 108 | 61 | 1,035 | 248 | 144 | 304 | 1,278,437 |
| The same, `memset` with zeros | 7 | 0 | 489 | 15,746 | 523 | 91 | 1,925,694 |
| The same, `memset` with another value | 0 | 0 | 4 | 0 | 0 | 196 | 802,844 |
| The same, `memmove` | 3 | 0 | 12 | 45 | 39 | 0 | 6,146 |
| The empty loop in the shell, `memcpy` | 88,890 | 66,673 | 11,165 | 267 | 11,174 | 0 | 856,064 |
| Read the file once, `memcpy` | 12 | 9 | 32 | 62 | 16 | 1,847 | 7,567,610 |

The shell copies nothing or one byte most of the time. Short fills with a
value other than zero hardly occur: 4 in a boot, 13 in `ls`.

**Commands in the shell of busybox.** Milliseconds that passed, the
smallest and the largest of 18 (six turns in each of three boots). Two of
three commands started busybox at an address where it had not run before;
the image then translates it, which takes about 1 s on x86_64 and 2 s on
aarch64. That time was measured apart and is left out.

| | aarch64, before | after | x86_64, before | after |
|---|---|---|---|---|
| Read a file of 3.4 MiB ten times | 1,151 to 1,180 | 440 to 474 | 874 to 1,288 | 345 to 483 |
| Read it once | 117 to 125 | 45 to 56 | 87 to 123 | 38 to 56 |
| Write it, from a file of half its size | 117 to 130 | 48 to 60 | 90 to 130 | 39 to 59 |
| Write 1.7 MiB, four times busybox | 79 to 90 | 34 to 48 | 57 to 83 | 26 to 46 |
| Start `true` ten times | 180 to 228 | 118 to 180 | 109 to 167 | 83 to 110 |
| `ls /` | 32 to 39 | 26 to 32 | 21 to 35 | 17 to 30 |
| 10,000 turns of an empty loop in the shell | 318 to 341 | 307 to 333 | 326 to 398 | 324 to 425 |
| Boot to the prompt (three boots, translation included) | 2,680 to 3,029 | 2,774 to 2,892 | 1,527 to 1,738 | 1,429 to 2,041 |

Reading and writing files takes 38 to 57% of the time it took (by the
medians as well as by the least). The shell's
loop and the boot did not change within what these runs can tell: a boot
copies and fills 4 MB, some 30 ms in the C loops, in two to three seconds.
What a command costs today is decided by the translation, not by
copying.

With these versions, on both machines: `build.sh` found all 24 expected
lines before and after, and the two logs of each machine hold the same
lines but for the number of functions (7,468 and 7,465), the size of the
initramfs, the memory that depends on it, and the place of `Unpacking
initramfs...`, which moves by a line or two from boot to boot; the kernel-lib check passed
18,000 of 18,000 calls with the C functions and 18,000 of 18,000 with the
machine's, the small-kernel check 28 of 28 tests. On aarch64
`KERNEL_FEATURES=all build.sh` found the 24 lines too.

## Shorter and cheaper code from the translator

2027-01-01, on rented machines with nothing else running: Linux aarch64 and
x86_64, 4 cores each, Debian, the project's VM release
`linux-pharo-20270101-884efbe`, Pharo 15 build 394. The kernel (7,465
functions) is in the tool image and boots to the shell of busybox 1.38.0
(`hush`), which the same image translates when it starts. Before is
llvm2pharo `16302c5`, after is `7150e4e`.

The work: a shell loop of 10,000 rounds that do nothing (four nested `for`,
body `:`), and `grep -c` over 267 KB of text. CPU time of the thread that
runs the image, in ms; the least of 8 and of 6 repetitions in a run, then the
median of 5 runs, with the versions in turn; in brackets the least and the
most of the 5. The clock there counts in steps of 10 ms.

| | arm64, before | arm64, after | x86_64, before | x86_64, after |
|---|---|---|---|---|
| Shell loop | 300 (290 to 310) | 230 (230 to 230) | 550 (480 to 590) | 380 (380 to 390) |
| `grep -c` | 420 (420 to 430) | 380 (380 to 390) | 630 (620 to 650) | 630 (620 to 650) |
| Ten times `/bin/true` | 60 (60 to 60) | 60 (60 to 70) | 70 (60 to 70) | 70 (60 to 70) |
| `ls /`, wall time | 9.3 (8.3 to 10.8) | 10.1 (8.2 to 10.7) | 10.2 (8.7 to 11.5) | 9.1 (8.6 to 13.6) |
| Boot to the prompt, busybox translated on the way | 3,170 (3,030 to 3,250) | 3,130 (3,060 to 3,250) | 2,030 (2,000 to 2,270) | 2,140 (2,030 to 2,250) |

All of these with 8 MB for machine code (next section); with the VM's 1.25 MB
the loop goes from 310 to 250 ms on arm64 and from 540 to 400 on x86_64.

Change by change, 4 runs each, 1.25 MB, each version with those above it
(and with the change to the frame described below, which made no
difference):

| With | Loop, arm64 | `grep`, arm64 | Loop, x86_64 | `grep`, x86_64 |
|---|---|---|---|---|
| Nothing | 305 | 445 | 535 | 640 |
| `llvm.memset` as stores or one copy of zeros | 305 | 440 | 530 | 660 |
| Minimum and maximum as a comparison and a jump | 295 | 445 | 535 | 675 |
| 64-bit words in memory compared in halves | 280 | 430 | 505 | 650 |
| Temporaries numbered by use | 255 | 410 | 420 | 650 |

Single runs differ by 10 to 60 ms, so the first two rows do not show in
these programs. They show in functions that do only that, called from a loop
(ns per call, the least of 27; a call of an empty function of this kind takes
10 on arm64 and 7 on x86_64):

| One call | arm64, before | after | x86_64, before | after |
|---|---|---|---|---|
| Clear 16 bytes | 92 | 22 | 90 | 13 |
| Clear 64 bytes | 146 | 64 | 144 | 36 |
| Clear 144 bytes | 214 | 86 | 210 | 74 |
| Clear 4,096 bytes | 2,040 | 1,787 | 1,698 | 1,411 |
| Unsigned minimum | 11 | 7 | 10 | 6 |
| Signed maximum | 13 | 9 | 11 | 8 |
| Are two 64-bit words in memory equal, both beyond 2^60 | 274 | 28 | 420 | 28 |

- **Large integers.** In 10,000 rounds of the loop 91,000 shifts to the left
  left the range of small integers. Nearly all were loads of 64-bit words by
  musl's allocator, which compares a random secret in each of its pages with
  its own copy, and the other 400 loads of times in the kernel; none was a
  shift in the C source.
- **Length of the methods.** The JIT leaves a method of more than about 2,170
  bytes of bytecode to the interpreter, which is 6 to 7 times slower
  (a limit on the instructions it makes room for).

| | busybox, before | after | The kernel, before | after |
|---|---|---|---|---|
| Methods | 701 | 701 | 7,465 | 7,465 |
| Bytes of bytecode | 236,268 | 224,582 | 1,198,019 | 1,173,349 |
| Methods over the JIT's limit | 20 | 17 | 36 | 35 |
| Methods that make an Array for their values | 18 | 18 | 26 | 26 |

  The stores that clear memory made one method of the kernel too long
  (`vsscanf`), and the numbering made it short enough again. No method is
  over the limit that was not before. In busybox `run_list`, which runs the
  loops of the shell, got under it: 2,352 to 1,958 bytes.

Tried and not kept:

- **More than 40 temporaries in the frame.** Giving a function 46 to 51
  slots, and less room to the expression stack, leaves 12 methods of busybox
  and 14 of the kernel that make an Array, from 18 and 26. The loop, `grep`
  and the boot took the same time or a little more: the Array costs little
  next to what such a long function does.
- **Dropping the lost bits before a shift by a variable amount**, as is done
  for constant amounts, so that a 32-bit value never passes 2^60. A function
  of seven such shifts takes 60 ns instead of 40 on arm64 when no bits would
  pass 2^60, and 800 instead of 925 when they do. In a whole boot fewer than
  100 such shifts leave the range, in the shell loop and in `grep` none.

The boot prints the same lines before and after.

## Room for machine code

The same machines and programs, llvm2pharo `16302c5`. The VM keeps the
machine code of the JIT in 1.25 MB unless `--codeSize` says otherwise. When
it is full, the VM throws out a part, moves the rest together, and compiles
again what is needed again. CPU time in ms, except where it says wall; the
median of 4 runs.

| | arm64, 1.25 MB | 2 MB | 4 MB | 8 MB | x86_64, 1.25 MB | 2 MB | 4 MB | 8 MB |
|---|---|---|---|---|---|---|---|---|
| `ls /`, wall | 33.7 | 17.4 | 10.1 | 9.6 | 33.2 | 14.0 | 10.1 | 10.1 |
| Ten times `/bin/true` | 220 | 100 | 70 | 70 | 170 | 100 | 70 | 70 |
| Shell loop | 305 | 260 | 290 | 275 | 535 | 520 | 560 | 540 |
| `grep -c` | 455 | 430 | 420 | 430 | 660 | 645 | 655 | 650 |
| Boot, busybox translated on the way | 2,885 | 2,840 | 3,305 | 3,165 | 2,050 | 2,025 | 2,125 | 2,135 |
| Times the room was full: boot | 28 | 9 | 2 | 0 | 17 | 8 | 1 | 0 |
| The same, loop and `grep` in 4 runs | 297 | 48 | 0 | 0 | 145 | 24 | 0 | 0 |

- Starting a program is what gains, 3 to 4 times: the kernel's methods for
  it had been thrown out by the time it was needed again.
- **Translating gets slower.** `tools/boot/boot.sh`, which translates the
  kernel and boots it: 18.5 to 19.5 s with 1.25 MB and 19.8 to 20.9 s with
  8 MB on arm64, 12.1 to 12.5 s and 12.9 to 13.4 s on x86_64. The garbage
  collector goes with it: after every collection of young objects that
  changed a method, the VM flushes the instruction cache for all of the
  machine code, not for what changed (`mapObjectReferencesInMachineCodeForYoungGC`
  in the VM's `Cogit`; read in its source). That this is the cause is
  reasoning. On a busy
  Neoverse-N1 translating was slowed by much more, from 3.7 to 7 s for
  busybox.
- With 64 MB for young objects as well (`--edenSize=64m`) there are 33
  collections in the boot instead of 101, and the boot with 8 MB takes 2,920
  and 2,025 ms.
- The run image: the kernel alone, from the start of the VM to the panic for
  want of an init, takes 97 ms with 8 MB and 136 with 1.25 on arm64, 118 and
  138 on x86_64 (wall time, the least of 8).
- `checks/small-kernel/check.sh` takes the same time with both.
- The image can carry the size too: `Smalltalk vm parameterAt: 47 put:
  8388608` and saving it works at the next start. The image loses it when it
  is saved again without setting it again, so the scripts pass the argument.

## Big methods compiled by the JIT

2027-01-01. The JIT of the VM left a method of more than 2,173 bytes of
bytecode, or of more than 64 KB of machine code, to the interpreter. The
branch `linux-pharo` of the VM now takes up to 17,465 bytes and 1 MB
([design](design/vm-changes.md#candidates)). Before is the VM at
`884efbed9`, after is the same with the two commits on top. Rented machines
with nothing else running, Linux aarch64 and x86_64, 4 cores, Debian; the
kernel and busybox of `versions.lock` at `a398577` (llvm2pharo `7150e4e`).
CPU time of the thread that runs the image, in ms; the median of 3 runs with
the VMs in turn. The clock counts in steps of 10 ms. `grep -c` reads 267 KB
of the kernel's messages.

| | Code zone | arm64, before | after | x86_64, before | after |
|---|---|---|---|---|---|
| Shell loop | 8 MB | 230 | 120 | 410 | 190 |
| `grep -c` | 8 MB | 390 | 120 | 690 | 120 |
| Ten times `/bin/true` | 8 MB | 10 | 10 | 30 | 20 |
| Boot to the prompt, busybox translated on the way | 8 MB | 3,060 | 3,100 | 2,420 | 2,530 |
| Shell loop | 1.25 MB | 250 | 150 | 410 | 220 |
| `grep -c` | 1.25 MB | 410 | 220 | 690 | 190 |
| Ten times `/bin/true` | 1.25 MB | 170 | 370 | 130 | 320 |

- **It needs the room.** With the VM's own 1.25 MB, starting a program gets
  two to
  three times slower. The big methods fill it: while `/bin/true` starts ten
  times it is compacted 39 times before and 70 after. With 2 MB it is 5 and
  21 times, with 4 MB never. Smaller limits lose less there and gain less:
  none keeps the gain of the loop and of `grep` and the speed of starting.
  The scripts passed `--codeSize=8m` when this was measured and pass 16 MB
  now ([below](#the-sizes-of-the-vm-and-the-kernel)).
- **Together with the numbering of temporaries.** The same with the
  llvm2pharo before it (`f75332f`), 8 MB, arm64: the loop takes 250 ms
  before and 120 after, `grep` 410 and 150. So of the two changes the VM's
  is the one that carries the loop, and `grep` takes something from both.
- **What is compiled now.** Read from the code zone of a VM that had run the
  shell, `grep` and `printf` (arm64): `printf_core` of musl (5,094 bytes of
  bytecode, 53 KB of machine code), `regexec` (11,809 bytes, 150 KB),
  `parse_stream` and `alloc_slot` are there after and not before. `run_list`
  (1,971 bytes) is there with both, since the temporaries are numbered by
  use; with the llvm2pharo before that it is 2,365 bytes, and there only
  after.
- **Ordinary Pharo code does not change.** Compiling the 140,646 methods of
  a Pharo 14 image takes 3.34 µs a method before and 3.31 after on arm64
  (the least of 5 rounds), a sort, a dictionary, strings and sends are
  within 1%, and start-up and memory are the same.
- **A mistake the simulator hid.** In the first VM built from the change,
  compiling took 3% longer. The generated C showed why: Slang turns a
  variable that only one method uses into a local of its function, so the VM
  forgot how much it had allocated and allocated 3 MB again and again. All
  the tests passed, because they run the Smalltalk. The fix is one name in
  `mustBeGlobalInFile:`.

## A kernel compiled inside

2027-01-01. TinyCC 0.9.27 runs under the kernel in the run image and
compiles Linux 2.4.26 for i386: 257 files, 6.7 million lines and 194 MB with
every header counted each time, one command, 2,083,431 bytes of result
([tools/tinycc](../tools/tinycc)). Rented machines, 4 cores, Debian; kernel
`687f044b0`, VM `9164d9c`, `--codeSize=8m`, 64 MiB for the machine. Seconds
as the kernel's clock counts them around the command; the machine does
nothing else. Before is llvm2pharo `139c8e4`, after is `87030ca`, which
pushes small integers without literals in methods with more than 255.

| | x86_64 | arm64 |
|---|---|---|
| The kernel, before | 85.5, 85.0, 84.9 | 70.4 |
| The kernel, after | 30.2, 29.9 | 32.1, 32.4 |
| The kernel by the same TinyCC on the machine itself | 3.1, 3.0, 3.1 | 3.0, 3.0, 3.0 |
| One file (`tccpp.c` of TinyCC), before | 0.40 | 0.32 |
| The same, after | 0.16 | 0.17 |

- **So it is 10 to 11 times slower than native code**, and was 24 to 28 times.
- **All results are the same** as those of the TinyCC on the machine itself,
  byte for byte: the kernel, a small program, one file of the kernel, and
  three of TinyCC.
- **One function made the difference.** TinyCC's tokenizer,
  `next_nomacro1`, had 303 literals, so the JIT left it to the interpreter,
  where 41% of all samples were. 191 of them were integers that fit in
  a bytecode. Compiling TinyCC with less inlining (`-Os`, or
  `-mllvm -inline-threshold=25`) left 276 and 274 literals and gained 4%.
- **Memory.** 64 MiB are enough, with the 14 MB of the sources as an
  archive and again as files. Of the 64 KiB stack of the program 22 KB were
  used.
- **Where the time goes now** (x86_64, samples every 5 ms, 97% in machine
  code): `next_nomacro1` 18.5%, `next` 8.5%, `memcmp` 7.7%, `parse_define`
  5.1%, `tok_str_add2` 2.8%, `next_nomacro_spc` 2.6%, `skip_or_save_block`
  2.3%, `parse_btype` 2.2%, `parse_comment` 2.0%, `tcc_assemble_internal`
  2.0%, `sym_push2` 1.8%, `post_type` 1.6%, `pharo_host_irq_restore` 1.6%,
  `memset` 1.5%, `macro_subst` 1.4%, `macro_arg_subst` 1.3%, `struct_decl`
  1.3%, `pharo_host_irq_save` 1.2%, `current_time` 1.0%, `strcmp` 0.9%.
  arm64 has the same order at the top. `tcc_assemble_internal` is still
  interpreted: its 18,199 bytes are more than the 17,465 the JIT takes.

## The sizes of the VM and the kernel

The VM's sizes are made for ordinary Pharo programs. Here a kernel of 11,693
methods runs, with programs on top. Each size was changed alone, 2027-01-01.
Rented machines with 4 cores and nothing else running, aarch64 (Neoverse-V1)
and x86_64; this repository at `865f78d`, the kernel with `net` and `proc`, the VM
at `ad14801`, which has the two repairs at the end of this section. Wall time in
ms, the median of 3 runs, the order reversed in every second round. The loop is
10,000 turns in the shell, `true` starts `/bin/true` 100 times, the boot
translates busybox on the way, TCP is two processes and 64 KB at a time.

First the counts, for one loop unless it says more:

| | How often | Cost |
|---|---|---|
| New objects collected (`--edenSize`, 16 MB) | once; in the boot 99 times, while the kernel is translated 1,016 | 4 to 6 ms of 173 or 185; 0.5 s of 2.3 or 2.6; 4 to 8 s of 25 to 28 |
| A process leaves its piece of stack (`--stackPageSize`, 2 KB) | 16,500 times; with TCP 46,000 a second | see below |
| No free piece of stack (32 pieces) | 70 to 80 | see below |
| The code zone is full (`--codeSize`, 8 MB) | never; with TCP and pipes 2 to 4 times | 4 ms each |
| A method is not in the lookup cache (1,024 entries) | 45 to 86; with TCP 8,000 a second | under 0.5% |
| An inline cache grows (6 cases) | 0 to 2 | none |
| The heap grows (by 16 MB) | never | none |
| Timer interrupts (`CONFIG_HZ`, 100) | 100 a second | 0.5 to 3%, from a kernel with 250 |

Then the sizes that are left. arm64 / x86_64:

| | Loop | `grep` | `true` | Boot | TCP, MB/s |
|---|---|---|---|---|---|
| As it was: 8 MB of code, 2 KB of stack, 32 pieces, 16 MB of eden | 173 / 185 | 188 / 153 | 197 / 189 | 2,574 / 2,265 | 222 / 224 |
| Code 4 MB | 179 / 207 | 193 / 169 | 198 / 217 | 2,541 / 2,398 | 239 / 203 |
| Code 16 MB | 174 / 193 | 192 / 156 | 203 / 220 | 2,697 / 2,562 | 217 / 213 |
| Stack 8 KB | 174 / 175 | 189 / 154 | 228 / 233 | 3,123 / 2,768 | 240 / 216 |
| Stack 16 KB | 162 / 171 | 190 / 164 | 225 / 231 | 3,244 / 2,730 | 256 / 218 |
| 128 pieces | 180 / 203 | 190 / 162 | 230 / 227 | 3,161 / 2,640 | 246 / 218 |
| Eden 32 MB | 174 / 186 | 192 / 149 | 198 / 222 | 2,478 / 2,279 | 214 / 233 |
| Eden 64 MB | 170 / 185 | 189 / 148 | 201 / 227 | 2,496 / 2,362 | 213 / 194 |
| Eden 128 MB | 171 / 181 | 193 / 152 | 202 / 212 | 2,407 / 2,223 | 220 / 213 |
| **Code 16 MB, stack 8 KB, eden 64 MB** | 162 / 169 | 190 / 153 | 196 / 213 | 2,530 / 2,285 | 226 / 207 |
| `CONFIG_HZ=250` | 176 / 186 | 191 / 157 | 201 / 215 | 2,669 / 2,313 | 239 / 199 |
| 256 MiB of linear memory | 173 / 184 | 190 / 152 | 199 / 189 | 2,649 / 2,272 | 222 / 204 |
| The VM without the repairs, sizes as they were | 175 / 186 | 191 / 153 | 200 / 194 | 4,750 / 2,261 | 227 / 206 |

The loop and `grep` differ by 3% between runs on arm64 and up to 10% on
x86_64, `true` by 15, TCP by 20.

- **Most sizes do not matter** here. What the three together gain is 6 to 9%
  of the loop. TCP gains nothing that shows above its spread.
- **Larger pieces of stack need the larger eden.** While the kernel is
  translated, 8 KB with 32 MB of eden or less takes 62 to 73 s in place of 28
  on arm64 and 63 to 86 in place of 26 to 28 on x86_64. All of it is in the
  collector: as many collections, each seven to ten times as long. With 64 MB or 128
  there is nothing of it. Why is not known. So `tools/boot/run.sh`, which
  does not translate, takes the three, and the scripts that translate take
  only the 16 MB for code.
- **16 MB for code.** After the shell, `grep` and `printf` an image that
  translates has filled 7.9 of its 8.4 million bytes, 4.9 of them with 1,512
  translated C functions. A byte of their bytecode becomes 11 to 12 bytes of
  machine code, and the 11,693 functions of the kernel would be 26 MB.
- Larger buffers for sockets (1 MB, 4 at most) change nothing that shows. 1 GiB of
  linear memory does not slow anything down.
- The counts of the lookup cache and the inline caches are from a VM that
  compiles neither big methods nor those with more than 60 literals.

**A long run**: TinyCC compiles Linux 2.4.26 inside
([above](#a-kernel-compiled-inside)), in the run image, twice each, in turn.
Seconds; all results have the same bytes.

| | arm64 | x86_64 |
|---|---|---|
| The VM without the repairs, sizes as they were | 31.1, 30.7 | 29.3, 27.5 |
| With the repairs, sizes as they were | 30.2, 29.9 | 28.5, 28.1 |
| Code 16 MB | 30.3, 30.4 | 28.8, 29.1 |
| Code 16 MB, stack 8 KB, eden 64 MB: what `run.sh` takes | 28.9, 28.1 | 25.4, 25.7 |

### Two mistakes of the VM, found on the way

Both are repaired in the VM of `versions.lock`, and no longer in the numbers
above, except for the last row.

- **On arm64 every megamorphic send was a miss.** The machine code for a send
  that meets many classes looks into the lookup cache at a place it computes
  with `XorCwR`, and that instruction left its result in the wrong register.
  The send then went through C and found the method there; in the boot that
  happened 53 million times. With the repair the boot takes 2,574 ms in
  place of 4,750, and translating the kernel 28 s in place of 47. One such
  send takes 13 ns in place of 63. Warm C code does not change: it sends to
  one class.
- **On arm64 a constant could change.** The JIT took an integer for an address
  when it looked like one in the code zone: from 1,677,721,600 on, for an
  eighth of the size of the zone. The method `^ 1677871600` answered
  another number after the code zone had been compacted, and with 8 MB the
  same happening stopped the VM. The larger the zone, the more numbers, so the 16 MB
  came with the repair. No constant of the kernel is in that range.

## What survives while a kernel is translated

2027-01-02, rented machines with 2 cores, x86_64 and arm64 (Neoverse-V1), this
repository at `23ecb35`, with a kernel of 7,478 functions from shortly before the
one in `versions.lock`. The VM looks for living
objects in the space for new ones 520 times while it translates the kernel, and
each time takes 3.6 ms on x86_64 and 6 ms on arm64. What takes the time is
moving the survivors, 20,000 to 120,000 of them.

Nearly all of them are the same ones again. Objects born since the collection
before were 3,400 and 7,100 while the bitcode is read, and 600 to 1,600 while
methods are made (counted at six collections, x86_64):

| Born while | Of 100 survivors | Still alive 16 collections later | At the end of the translation |
|---|---|---|---|
| the bitcode is read | 67 `Association`, 13 `L2PBlock`, 13 `L2PInstruction`, 5 `ByteString` | 99 | 32 |
| methods are made | 39 `Association`, 16 `Array`, 7 `OrderedCollection`, 7 `IdentitySet`, 2 `CompiledMethod`, the builder's `OCIR...` | 4 | 2 |

The VM moves the survivors between two spaces and gives some to old space only
when one is more than nine tenths full, and then the oldest tenth. So what the
reader made went back and forth until the kernel was done. Parameter 6 of the VM
says how much stays; llvm2pharo's `scripts/load.st` sets it to 0.

Median of ten rounds on x86_64 and eight on arm64, the forms in turn on one
machine; in brackets the 95% interval of the ratio to the VM as it is:

| | Translating, x86_64 | Boot, x86_64 | Peak memory | Translating, arm64 |
|---|---|---|---|---|
| As it is | 13.9 s | 2.17 s | 485 MB | 14.7 s |
| **Parameter 6 at 0** | 12.6 s, 0.90 [0.88, 0.94] | 0.92 [0.86, 0.98] | 1.00 | 12.1 s, 0.83 [0.79, 0.85] |
| and parameter 55 (growth before a full collection) at 1.0 | 0.89 [0.86, 0.95] | 0.87 [0.82, 0.91] | 1.03 | 0.81 [0.77, 0.84] |
| and 64 MB of eden | 0.94 [0.88, 0.99] | 0.88 [0.86, 0.95] | 1.11 | |
| The reader's objects made in old space from the start | 0.97 [0.91, 1.01] | 1.02 [0.94, 1.04] | 1.00 | |
| The same, with parameter 6 at 0 | 0.90 [0.86, 0.92] | 0.91 [0.82, 0.94] | 0.95 | |

On arm64 the peak is 11% higher with parameter 6 at 0, 480 MB in place of 433.

**A larger eden alone makes it slower**: 32, 64 and 128 MB took 1.11, 1.16 and
1.12 of the time (three rounds). The survivor spaces grow with it, so they are
full less often, and more is moved back and forth.

## Threads

2027-01-02, GitHub's runners with 4 cores. Programs of one thread before and
after threads were added, with the kernel, the translator and the C library
of each side ([experiments/program-speed](../experiments/program-speed)).
After divided by before, the median of nine rounds in each of six boots, in
two runs
([first](https://github.com/linux-pharo/linux-pharo/actions/runs/53262358988),
[second](https://github.com/linux-pharo/linux-pharo/actions/runs/53263671636)):

| Part | arm64 | x86_64 |
|---|---|---|
| A loop that calls a function | 1.005, 0.998 | 1.004, 0.977 |
| A loop over words in memory | 0.996, 0.995 | 1.004, 0.945 |
| `malloc` and `free` | 1.010, 0.997 | 1.022, 0.997 |
| `snprintf` | 1.007, 0.992 | 1.001, 0.997 |
| `putc` | 1.000, 1.004 | 0.958, 0.964 |
| `getppid` | 1.003, 0.998 | 1.007, 0.980 |
| `vfork` and `execve` | 1.033, 1.009 | 1.013, 1.000 |
| `posix_spawn` | 1.016, 0.984 | 0.992, 0.979 |
| `fork` | 1.039, 1.002 | 1.018, 0.990 |
| A loop of the busybox shell | 1.018, 1.014 | 1.026, 0.988 |

Between the two runs the image's search for the bottom of a program's calls,
which `vfork` and `fork` use, became a little cheaper. Whether that or the
machines made the difference was not looked at: the same side differs by 4%
from one run to the other.

pigz 2.8 compressing 385 kB with three threads took 3.5 s on a busy arm64
machine, translating pigz included, and 34 ms outside.

## Starting a program again

2027-01-02, GitHub's runners with 4 cores, two of each kind. The kernel and
the image before and after the loader stopped reading files it knows
([user-space.md](design/user-space.md#a-file-that-was-started-before)), in
turns in one job, eight boots of each
([run](https://github.com/linux-pharo/linux-pharo/actions/runs/53270196888)).
Milliseconds of CPU time of the VM's thread, the median of the eight boots;
each boot gives the median of nine rounds. After divided by before is the
median of the eight pairs. busybox is 575 KB of bitcode, and both commands
are busybox.

| Job | Xeon 8573C | EPYC 7763 | Neoverse-N2 | Neoverse-V3 |
|---|---|---|---|---|
| `/bin/true` 200 times, before and after | 594, 97 | 545, 103 | 498, 114 | 426, 65 |
| After divided by before | 0.16 | 0.19 | 0.23 | 0.15 |
| `ls /` 100 times, before and after | 345, 95 | 320, 96 | 298, 103 | 250, 69 |
| After divided by before | 0.28 | 0.30 | 0.35 | 0.27 |
| A loop of the shell, 10,000 rounds | 0.99 | 1.00 | 1.01 | 1.00 |
| `grep -c` in 267 KB | 0.99 | 1.01 | 0.99 | 0.99 |
| From the start to the prompt | 1.01 | 1.00 | 1.01 | 1.01 |

Where one start of `/bin/true` spent its time, in microseconds of the
clock, from one round of 200 in which the calls of the loader were timed:

| Part | Xeon 8573C | Neoverse-N2 |
|---|---|---|
| The kernel reads the file | 302 | 319 |
| The image copies it | 272 | 244 |
| Hash of all bytes | 787 | 530 |
| Everything else, before; the same after | 608; 490 | 638; 570 |

The first three rows are gone. In the last one, the initial contents of the
variables are 17 to 20 and the arguments and tables on the stack 67 to 83;
most of the rest is the shell, `vfork`, the program itself and its end.

The rows of this table add up to less than what a start took in the
untimed rounds (about 3 ms on the Xeon). The likely difference is what it
costs the image to have a new object of 575 KB for every start: the timed
round makes a second one, and that took another 1.7 ms. It was not
separated further.

## Guests on the real CPU

2027-01-02, on GitHub's machines for x86_64 (`.github/workflows/kvm.yml`).
[kvm.md](design/kvm.md) says how it works. Their `/dev/kvm` belongs to root
and the group `kvm`; the workflow opens it to every user. The machines for
arm64 have none.

From Pharo, without a Linux in the image (`checks/kvm`), in every run so far:

| | |
|---|---|
| From one exit of a guest to the next (`out dx, al` in a loop, 2,000 times) | 99, 123, 75, 46, 31 and 47 us |
| A process that waits 10 ms each time, for one second alone | 90, 63, 90, 80, 90 and 62 times, longest gap 12.0, 25.2, 11.7, 124.7, 13.6 and 28.2 ms |
| The same while a guest keeps its processor busy | 90, 40, 90, 90, 91 and 51 times, longest gap 11.6, 28.3, 12.1, 11.6, 11.7 and 28.2 ms |

The numbers of the last two rows belong together: one pair, one after the
other. The second pair and the third are from one machine. A bad second
happens with and without a guest, and what makes one was not looked for. The
first run had nothing to compare with; it saw 69 times and 28.1 ms while a
guest ran.

From a program of the Linux in the image, and the same source as a program of
the machine itself (`tools/kvm/run.sh`), three runs, two on Granite
Rapids and one on an EPYC of family 19h, model 11h:

| | Inside | Outside |
|---|---|---|
| One exit of a guest, 2,000 times | 55.5, 51.9 and 64.7 us | 11.0, 10.9 and 7.2 us |
| An x86_64 Linux 7.4 from its start to its end, 12,200 to 14,100 exits | 2,023, 1,541 and 1,566 ms | 1,309, 885 and 760 ms |

In the first run the guest's program slept for 1 second of that time, in the
others for 0.6.

Almost all of the exits of that Linux are its serial port, two for every
character. What the guest computes between two exits runs at the speed of the
processor, which is why it is not slower than that.

Docker in an ordinary Linux, started by kvmtool as a program of the Linux in
the image, and by the same kvmtool on the machine itself
(`.github/workflows/docker-inside.yml`, [`tools/kvmtool`](../tools/kvmtool)):
Alpine 3.25.1, Docker 29.10.2, one processor and 512 MiB for the guest. Three
runs without a network, each side on a machine of its own, which was not
always of the same kind.

| | Inside | Outside |
|---|---|---|
| From the start of kvmtool to its end: Alpine, `dockerd`, two images from files, two containers | 11.0, 11.5 and 14.2 s | 6.8, 6.8 and 8.6 s |
| By the guest's clock, until `docker run hello-world` has ended | 6.4, 7.0 and 8.1 s | 6.2, 6.2 and 7.9 s |

The translation of the kernel (11 s) and the start of the Linux in the image
come before that. Not looked for: where the seconds before the guest's clock
starts go; kvmtool copies 90 MB of files into its memory in them.

## A computer with its parts

2027-01-02. What [computer.md](design/computer.md) describes, on a rented
machine with 4 processors (Xeon at 2.2 GHz, x86_64), one run each unless it
says otherwise.

`/dev/kvm` and a `/dev` that fills itself, in every kernel, before and after
(the host's date and the name of the machine came later and are not in it):

| | Before | After |
|---|---|---|
| Functions | 7,573 | 7,596 |
| Run image | 14,265,328 bytes | 14,277,176 bytes |
| From `start_kernel` to the first program, middle of 15 starts | 0.108 s | 0.109 s |

The kernel of the computer, with disks, ext4, the network, `/sys` and users,
has 14,681 functions. It takes 5.8 minutes to compile there and 41 seconds to
translate, once. The image that holds it is 77 MB, because it is the full
Pharo image, which has the FFI that `/dev/kvm` needs.

The same guest as in [the section above](#guests-on-the-real-cpu), started by a
program on a disk of this computer, ran on the real processor of GitHub's
x86_64 machine (`.github/workflows/computer.yml`).

From `tools/computer/power-on.sh` to `login:`, and from `reboot` to `login:`
again, with the services stopped and the disk unmounted, one run each:

| | To `login:` | After `reboot` |
|---|---|---|
| GitHub's x86_64 machine | 0.6 s | 2.4 s |
| GitHub's arm64 machine | 0.6 s | 2.4 s |
| The rented machine, two runs | 1.2 and 1.1 s | 2.8 s, once |

Two seconds of a restart are pauses of busybox's `init`.

The power fails (`checks/disk`): a program writes, renames and deletes files
and calls `sync` after each of 60 rounds, which makes 1,200 to 1,700 writes and
flushes, about 183 of them flushes. At 200 moments of that, drawn at random,
with any part of the unflushed sectors lost, `e2fsck` repaired every disk, and
every file that had been flushed was there, on x86_64 and on arm64. With the
flushes left out of the same replay (a record made on arm64), 23 of 30 disks
were broken or had lost a file.

## What was read, and what was not

The design cites sources by link. Everything cited was fetched and read on
2026-12-31, at these versions:

| Source | Version or branch |
|---|---|
| torvalds/linux | `master` (the `Makefile` says 7.4) |
| lkl/linux | `master` |
| joelseverin/linux-wasm | `master` (kernel 7.0, LLVM 18.1.2, musl 1.2.5, busybox 1.36.1) |
| joelseverin/linux | branch `wasm-7.0` (comments and configuration were read; the implementation was not read through) |
| tombl/linux | branch `wasm`, `arch/wasm/Kconfig` only |
| pharo-project/pharo | branch `Pharo14` |
| pharo-project/pharo-vm | branch `pharo-12` |
| llvm/llvm-project, WebAssembly/tool-conventions, WebAssembly/binaryen, WebAssembly/wabt, oracle/graal | default branches |

Not read, or read only in part:

- The Lowcode paper ([HAL hal-01353884](https://hal.science/hal-01353884)):
  only its title and abstract, through a search result.
- How Linux/Wasm enters system calls, and how its musl replaces `vfork` with
  `clone`.
- The repositories that use LLVM from Pharo (found by searching GitHub
  repositories for "pharo llvm"): names and descriptions only.
- wabt's `wasm2c` README: that it exists, and its headings.
- GitHub code search was not available; only repository search was used. A
  statement such as "no such tool was found" means exactly that.
