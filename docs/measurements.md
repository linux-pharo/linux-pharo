# Measurements

Numbers measured so far, with how they were taken.

**Read them as rough guides.** Unless a section says otherwise, each number
is a single run on a small shared machine (Linux aarch64, Ubuntu, 2 cores)
while other work was running on it. They were taken to choose between
designs, not to be quoted or compared across machines. Anything that a
decision depends on will be measured again properly; what is still to be
measured is listed in [design/plan.md](design/plan.md#what-to-measure).

All of this is from 2026-12-31.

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
  Upstream's test suite (`VMMakerTests`) has **not** been run against it.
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
