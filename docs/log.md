# Log

Dated notes on what was tried and what changed, oldest first under each
heading. Failures and changes of direction stay in. The first section is for
the project as a whole; the others are one per repository.

Reasons behind the turns are written out in
[decisions/](decisions/README.md); numbers are in
[measurements.md](measurements.md).

## Project

### 2026-12-31

The whole first day, in order.

- **The idea.** Add the Pharo VM to Linux as an architecture, `arch/pharo`,
  so that the kernel boots inside a Pharo image. Two things it is not: a CPU
  emulator written in Pharo that boots a normal kernel, and ordinary use of
  Pharo on Linux.
- **Survey.** Read how User Mode Linux, LKL and the Linux/Wasm port put a
  hosted kernel into `arch/`, and what the Pharo VM offers as a machine
  ([design/prior-art.md](design/prior-art.md),
  [design/machine.md](design/machine.md)). The result was that LKL is the
  model for the host side and Linux/Wasm the model for building the kernel
  for something that is not machine code.
- **First route: through WebAssembly.** Linux/Wasm already compiles the
  kernel to wasm, so the first plan was to translate wasm functions to Pharo
  methods. It was chosen because it was the fastest and safest way to a boot.
- **Turn 1: LLVM instead of WebAssembly.** The maintainer suggested that
  going through LLVM looked more interesting and the result more meaningful.
  Judged again with "how interesting" and "what is it worth to others" added
  to speed and safety, the plan changed: nothing but the program sits between
  C and Pharo, and the translator is useful outside the kernel. WebAssembly
  stays as the reference to check results against, and as a fallback
  ([0001](decisions/0001-read-llvm-ir-not-wasm.md)).
- **Two ways through LLVM.** Read LLVM IR from Pharo now; decide on a real
  `--target=pharo` backend after the kernel runs
  ([0002](decisions/0002-llvm-backend-later.md)). The triple is borrowed from
  wasm32 ([0005](decisions/0005-borrow-the-wasm32-triple.md)).
- **Small experiments** done while writing the design: libLLVM answered FFI
  calls from Pharo; a loop with two entry points, built from raw jumps, gave
  the right results under the JIT; `opt -passes=reg2mem` removed all phi
  nodes from a test function. Whether the whole kernel can be compiled to
  bitcode was not tried.
- **Turn 2: change the VM as well.** The next proposal was to keep the stock
  VM and aim for a small init, because that shows something running soonest
  and works with anyone's Pharo. The maintainer judged that changing the VM
  too was the stronger plan overall. The measurements agreed once they were
  looked at that way: a multiplication that overflows into a large integer
  costs about 520 ns against about 10 ns for a memory access, and the JIT
  gives up on methods with more than 60 literals. The proposal had again
  leaned towards "fast and safe"
  ([0006](decisions/0006-change-the-vm-too.md)).
- **Where the VM changes live.** The maintainer already has pull requests
  going into pharo-vm and asked for a branch that can catch up with upstream
  by rebase. Decided: a fork under the project's organization, one branch,
  rebased ([0007](decisions/0007-pharo-vm-fork-rebased-branch.md)).
- **Images.** The maintainer asked whether the standard image is not too
  heavy. Measured: 60 MB and about 4 s to start against 8.4 MB and about
  0.3 s for the minimal image that Pharo publishes. Plan: a tool image and a
  run image ([0003](decisions/0003-two-images.md)).
- **Repositories.** Redrawn from scratch after turn 2 and the image plan:
  four repositories, the translator on its own from the start
  ([0008](decisions/0008-four-repositories.md)). A correction made on the
  way: Linux/Wasm consists of three repositories, not two; it also has a fork
  of LLVM.
- **Turn 3: public from the first day.** The proposal was to publish the
  translator once its first function ran. The maintainer asked why not
  everything from the start, since this process is what the history should
  keep ([0009](decisions/0009-public-from-the-first-day.md)).
- **Scope.** "llvm2pharo" suggests that other languages work too. A first
  answer went in that direction (C++, Rust, what each would need). The
  maintainer cut it back: stop at what Linux needs
  ([0004](decisions/0004-scope-is-what-linux-needs.md)).
- **Turn 4: the name.** The project was called pharo-linux until now. With
  the outline visible and no repository created yet, the organization was
  renamed to linux-pharo, and then the VM branch and every working name with
  it ([0011](decisions/0011-the-name-is-linux-pharo.md)).
- **First repository published:** llvm2pharo.
- **Turn 5: one place for documentation.** Decision records and the log had
  started in llvm2pharo. They were moved to a new entry repository, created
  earlier than planned for this purpose
  ([0010](decisions/0010-documentation-lives-here.md)). The same day:
  everything public is written in English
  ([0009](decisions/0009-public-from-the-first-day.md)).

- **Base version.** The first day's work ran on Pharo 14, the stable
  release, because that is what the download script hands out. The
  maintainer moved the project to Pharo 15, the version under development,
  with a pinned image; changes for upstream pharo-vm stay on Pharo 14, which
  upstream's build uses. llvm2pharo's 20 tests pass on Pharo 15.0 build 394
  ([0012](decisions/0012-build-on-pharo-15.md)).

A pattern worth noting from this day: three times the working proposal was
the quickest and safest option, and three times the maintainer chose the
option with the more valuable result. The decision records now state the
yardstick explicitly: speed, certainty, interest, and worth to others.

### 2027-01-01

- **Other operating systems.** The maintainer asked whether Ubuntu, Arch,
  Fedora, FreeBSD and FreeDOS could run, and then set the frame: the
  result that is of use is the Linux. They went into the
  [plan](design/plan.md#after-the-shell) as demonstrations, each an
  emulator written by others running on this Linux, apart from the main
  road (the shell, `fork`, a small musl distribution). Candidates and
  guesses are in [guest-systems.md](design/guest-systems.md). What they
  all turned out to need is `fork`, which a kernel without an MMU does not
  have; four ways to provide it are laid out in
  [0018](decisions/0018-fork-without-an-mmu.md), proposed and not decided.
  Nothing of this has been tried.
- **`fork`, tried before the kernel has it.** Every one of the four ways
  needs the same first step: copy the chain of contexts of a process in the
  middle of its calls, and have the parent and the child both return
  through it. A program that forks was run on a stand-in for the kernel
  ([experiments/fork-copy](../experiments/fork-copy)) with the memory
  handled as the proposed way would: copied once, and exchanged when the
  other side runs. It works, 1,001 calls deep, with methods the JIT had
  compiled. Found on the way:
  - Copying the contexts is not enough. A translated function with more
    values alive than a method has temporaries keeps the rest in an Array,
    and a copy of the context shares it: parent and child then overwrite
    each other's values. The copy has to take such Arrays along, and
    blocks and exceptions when Smalltalk code is among the frames.
  - The primitive that copies bytes inside a ByteArray moves one byte at
    a time. The C library's `memcpy` did the same copy 12 to 18 times
    faster.
  - A child of `vfork` must not return from the function that called it,
    here as elsewhere: its next call overwrote the variables of all 11
    frames of its parent. The design had said it could.
  - Asking the VM whether a method has machine code (primitive 216)
    compiles the method, and asking about every method before anything
    had run stopped the VM.
- **`fork` decided, as a working plan**: option 3 of
  [0018](decisions/0018-fork-without-an-mmu.md), copy at `fork` and exchange
  at the switch, with the child first. Two of three reviews chose it; the
  third preferred addresses relative to a base, whose switches cost the same
  whatever the size of the process. The half in the kernel comes next, and
  it is the untested one.

  Numbers: [measurements](measurements.md#fork-on-a-stand-in-for-the-kernel).
- **Turn: every process gets a memory of its own, and `fork` works.**
  The plan for `fork` was not built. Before its half in the kernel was
  started, the option that an earlier record had set aside in a paragraph
  was put on the same stand-in: one `ByteArray` for each process, and the
  kernel reaching it only through its accessors for user memory.
  - On the stand-in a switch cost nothing where the exchange cost
    1.5 ms for 1 MiB, and a word read by the kernel cost 9 ns more.
  - Under the real kernel it booted at the first attempt, with no generic
    file of the kernel changed, and the C library's `fork` passed its
    test in that same boot. busybox's `ash` needed one fix in the
    translator: a constant in which the address of a table counts with a
    minus sign.
  - Two things went wrong on the way, and both were about allocating. A
    fork that made a new `ByteArray` for the child took ten times the
    copy. The memory of a process that has ended is the next child's
    now. And `ByteArray>>copy` falls back to a loop in Smalltalk when the
    VM has no free chunk: 234 ms for 16 MiB.
  - A `fork` that the image refused for lack of memory ended the shell:
    the task that was never started released the host task of its maker.
    That mistake was older than `fork` and is fixed.

  Three of three reviews chose this form
  ([0025](decisions/0025-a-memory-of-its-own-for-every-process.md)).
  What it gives up: memory shared between processes, and reading another
  process's memory, so `ps` shows names without arguments. Numbers:
  [measurements](measurements.md#a-memory-of-its-own-for-every-process).

## llvm2pharo

Repository: <https://github.com/linux-pharo/llvm2pharo>

### 2026-12-31

These entries were written in llvm2pharo's own `docs/log.md` and moved here.

- First code: the binding to libLLVM and the bitcode reader. LLVM references
  are passed over the FFI as plain integers, not as `ExternalAddress`
  objects. They are opaque anyway, and integers are cheap dictionary keys.
- The diagnostic handler of the LLVM context is an FFI callback. It works on
  Linux aarch64, and gives the reason when a file cannot be read ("Invalid
  bitcode signature") instead of a line on stderr.
- **Loading failed at first** on Linux aarch64: Pharo 14 needs VM 10.3.9 for
  UUIDs, the newest prebuilt VM for this platform is 10.2.1, and Monticello
  creates a UUID for every package it loads from Tonel. `scripts/load.st`
  now installs a fallback in the unsaved image. This goes away with a newer VM.
- Bitcode from a newer producer: rustc 1.99.1 (LLVM 23.1.1) output for a
  two-instruction function was refused by `llvm-dis` 21 and 22 ("Invalid
  summary version 14"), but libLLVM 21.1 and 22.1 read it through
  `LLVMParseBitcodeInContext2`, which does not parse the summary. Larger
  files from a newer producer can still fail on unknown attribute kinds, so
  the rule stays: read with a libLLVM as new as the writer.
- Loading the three packages and reading the test bitcode takes under two
  seconds on this machine; the FFI walk is not a bottleneck at this size.
- Published. The first commit message still names the project pharo-linux;
  the second commit is the rename. At that point nothing was translated to
  methods.
- The first translation works: the four functions of `tests/c/basics.c` give
  the reference's results for 1,000 inputs each. It worked on the first run
  of the comparison, which says more about the size of the functions than
  about the translator; the instruction set it covers is tiny.
- Built with `OCIRBuilder`. Two things were not as planned:
  - Its jump labels are single-use: `jumpAheadTarget:` resolves one pending
    jump and `jumpBackTo:` consumes one announced target. A block entered by
    several branches needs the target announced once per branch. That is
    enough for arbitrary control flow, including loops with two entries.
  - `pushLiteral:` puts every integer except a few special ones in the
    literal frame. The plan was to push constants with the push-integer
    bytecode and keep literals for selectors, because the JIT does not
    compile methods with more than 60 literals. A function with many
    distinct constants will hit that limit until the tool emits those
    bytecodes itself.
- One measurement, one run, on a shared machine (`scripts/measure.sh`; the
  reference is node calling the WebAssembly export in a loop):

  | Case | Pharo method | WebAssembly in node |
  |---|---|---|
  | `mix_loop`, 255 rounds | 6,150 ns | 342 ns |
  | `mix_loop`, 0 rounds | 66 ns | |
  | `struct_ptr` | 2,790 ns | 30 ns |
  | `func_ptr` | 143 ns | 16 ns |
  | `mul64`, small values | 588 ns | |
  | `mul64`, large values | 2,430 ns | 17 ns |

  32-bit code is about 20 times slower than the reference. 64-bit code is
  about 100 times slower even when the values are small: the wrap-around is
  `bitAnd: 16rFFFFFFFFFFFFFFFF`, that mask is a LargePositiveInteger, and
  `bitAnd:` with a large integer argument leaves the fast path whatever the
  receiver is. `struct_ptr` is slow for the same reason, not because of its
  memory accesses.
- Isolated the 64-bit cost (`scripts/measure.sh` now times it): adding two
  small integers and wrapping with `bitAnd:` takes about 2 to 3 ns with the
  32-bit mask and about 205 ns with the 64-bit mask, on values that never
  leave the SmallInteger range.
- **Changed**: for types wider than 60 bits the wrap is now behind a test. A
  sum or product that is still a SmallInteger needs no wrap; a difference or
  a sign-extended value needs one only when negative. Same run conditions:

  | Case | Before | After |
  |---|---|---|
  | `struct_ptr` | 2,400 ns | 280 ns |
  | `mul64`, small values | 495 ns | 70 ns |
  | `mul64`, large values | 2,093 ns | 2,433 ns |

  Values at or above 2^60 are still large integers and still slow. A negative
  64-bit number is always one of those in this unsigned representation;
  whether 64-bit values should be kept signed instead is open.
- The translated methods are small next to the method limits (63
  temporaries, 60 literals for the JIT): the largest, `mix_loop`, has 43
  temporaries, 13 literals and 306 bytes of bytecode. It has 47 instructions;
  kernel functions are routinely larger, so sharing temporaries between
  values that are not alive at the same time comes next after coverage.

Entries up to here correspond to llvm2pharo commit `5dc5939`.
- **The reference inputs stepped on undefined behaviour.** `func_ptr` calls
  `op_sub` with INT_MIN, a signed overflow. The WebAssembly reference and
  the translation agreed, but a native `clang -O2` build answered differently
  for 4 of the 1,000 inputs. The test C is now compiled with
  `-fno-strict-overflow`, as the kernel is, which defines the wrap-around;
  `-fno-strict-aliasing` and `-fno-delete-null-pointer-checks` are added for
  the same reason: the tests should see the C dialect the kernel is written in.
- **Where the time goes was not where it was assumed to be.** The design
  took `+` and `bitAnd:` for fast because they are special sends. Reading
  the machine code the JIT wrote for `mix_loop` (`scripts/jit-code.sh`)
  showed that only arithmetic with a constant operand is inline; between two
  variables `+` is a send, and `*`, `bitShift:` and `bitXor:` always are.
  Seven sends per round are 60% of that loop's time.
- Tried to remove sends in the translator, by hand: exclusive or as
  `(a bitOr: b) - (a bitAnd: b)`, a left shift and a multiplication as
  additions. All three are slower than the sends they replace
  (`scripts/breakdown.sh`). Sends can only be removed in the VM.
- **A cliff in ordinary code.** `struct_ptr` takes about 250 ns with a
  positive balance and 11,000 to 21,000 ns with a negative one: a negative
  `int` widened to 64 bits is 2^64 minus something in the unsigned
  representation, a large integer, and every operation on it leaves the
  fast path. The 1,000 reference inputs did not show it because they compare
  results, not times. Keeping 64-bit values signed comes first
  ([performance](design/performance.md)).
- The first measurements above were taken with `perform:withArguments:`,
  which costs about 50 ns by itself. `func_ptr` is 109 ns, not 143.
- Counting decides what to build: `scripts/census.sh` prints how often each
  instruction and intrinsic occurs in a set of bitcode files, and what of it
  the translator refuses, with the functions. For that, the reader had to
  stop stopping: it notes what it cannot represent and goes on.
- **libLLVM crashed the VM twice** while reading kernel bitcode. Printing an
  inline assembly value with `LLVMPrintValueToString` is a null dereference
  when the value has no module; unknown constants are now named by their
  kind. And LLVM 22 took the case values of a `switch` out of its operands
  (`LLVMGetSwitchCaseValue` is new); reading them the LLVM 21 way from
  libLLVM 22 reads past the operands. The C API is stable, except where it
  is not: the reader asks the library's version.
- Values now share temporaries. Liveness per block, one interval per value,
  linear scan. Of 236 kernel functions tried, one (`__sort_r`) has more
  values alive at once than a frame holds; the surplus goes to a temp
  vector. The limit that bites first is not 63 temporaries but the frame of
  56 slots for temporaries and stack together, so 40 are kept direct.
- Moved to Pharo 15 (build 394), pinned in `scripts/pharo-version`. The 24
  tests of that day passed unchanged; what the tool relies on (bytecode
  encoder, `OCIRBuilder`'s jump methods, method limits, the `ByteArray`
  primitives) is the same in the Pharo 14 and 15 images.
- Variable arguments: the caller writes them to the C stack and passes their
  address; `va_start` stores it. That is what the `va_arg` code clang emits
  for wasm32 reads, with `llvm.ptrmask` to align 64-bit values. Before this,
  a variadic call pushed five arguments for a three-argument selector, and
  the bytecode builder said "stack out of sync".
- **A function ran wrongly depending on the order of its blocks.** clang
  placed a loop's exit block before the loop; emitted in that order the
  block was reachable only by a backward jump, and after the first backward
  jump temporaries held garbage (an address became another value plus 4).
  The bytecode read correctly by hand. Emitting blocks in reverse postorder,
  so that a loop is entered by falling into it as in compiler-made methods,
  made it correct. What goes wrong in the VM is not isolated; the suspicion
  is the switch from interpreter to machine code at a backward jump.
- **The kernel's `lib/` compiles to bitcode without the kernel's build
  system**: unpatched clang 21, the wasm32 triple, nine small `asm/` headers
  written for a machine with one CPU and no MMU, a hand-written
  `autoconf.h`, and `asm-generic` for the rest. Three things had to be
  found: `EXPORT_SYMBOL` must be off (its assembler directives are what the
  wasm assembler rejects), the kernel needs `-fms-extensions`, and a kernel
  tree that was built before leaks its `include/generated/` into the build
  (the first green run used another architecture's `rq-offsets.h` without
  anyone noticing; it is a placeholder now, and the check also passes from a
  clean v7.4-rc1).
- **The "translate part of `lib/`" stage is reached.** Nineteen files
  (`string`, `string_helpers`, `sort`, `list_sort`, `bsearch`, `kstrtox`,
  `cmdline`, `hexdump`, `vsprintf`, `uuid`, `bitmap`, `find_bit`, `hweight`,
  `crc16`, `crc32`, `div64`, `gcd`, `int_sqrt`, `ctype`; 262 functions,
  16,263 instructions) are translated and compared with the same bitcode as
  WebAssembly through 17 driver functions, 1,000 inputs each: 17,000 calls,
  all equal, including `snprintf` and `sscanf`. One function is left out
  (`mul_u64_add_u64_div_u64`: 128-bit integers and `ctlz`). Reading,
  translating and running everything takes under a minute on two cores.
  The check is `checks/kernel-lib` in this repository.
- `vsnprintf` found the last difference: the reference printed strings and
  the translation printed "(efault)". The kernel treats an address below the
  page size as a bad pointer, and the translator had put globals at 1 KiB.
  They start at 64 KiB now.
- Workflows for GitHub Actions exist for the tests of llvm2pharo and for
  `checks/kernel-lib` (x86_64 and arm64). Neither has run yet.
- **64-bit values are kept signed now.** Unsigned, every small negative
  number was a large integer; signed, only values beyond 2^60 in either
  direction are. `struct_ptr` with a negative balance takes what it takes
  with a positive one (323 ns each on a busy machine, one run), instead of
  fifty times more. Unsigned operations bring a negative value into unsigned
  range first, results are brought back into range only when they are not
  small integers, and a 32-bit multiplication that could pass 2^60 splits one
  factor into 16-bit halves. Values beyond 2^60 are still slow. The reference
  inputs now include values around 2^31, 2^32 and 2^60 to 2^63, and their
  negatives.
- **A primitive of the released VM is wrong.** On VM 10.2.1 (aarch64),
  `ByteArray>>int64AtOffset:` answers 1152921504606846975 after
  -1152921504606846977 was stored, and for 2^60 + 5 an integer that prints
  the same and is not equal. The bytes in memory are right. A VM built from
  current sources answers correctly, so it is the old release, not upstream.
  The translator reads 64 bits as two 32-bit halves and does not depend on
  it. The new boundary inputs found it at once; the old inputs never did.
- The first runs on GitHub Actions failed for reasons a machine with history
  hides: with an empty home directory Pharo wants a UUID for the computer at
  startup, before any of our code, and the VMs cannot give one (fixed with
  `--no-default-preferences`); and the newest x86_64 VM does not fit the
  image's Iceberg (`git_libgit2_init` not found), so x86_64 uses 10.3.2.
- A reference input can make a test endless without being wrong: with the
  new inputs near powers of two, one kernel-lib driver asked the kernel's
  subtracting division for a quotient of 2^27. The driver bounds it now.
- **The whole kernel was counted** (the Linux/Wasm tree, its no-MMU
  configuration, 498 bitcode files): 9,756 functions, 515,572 instructions,
  read and translated in 1 minute 35 seconds. What is missing, by frequency:
  `fence`, `atomicrmw`, the inline assembly behind Linux/Wasm's `current`,
  `cmpxchg`, `memmove`, indirect calls with more than four arguments, and
  about thirty smaller kinds. Three functions do not fit a method frame.
  The list is in [tools/kernel-bitcode](../tools/kernel-bitcode).

### 2027-01-01

- What the whole kernel still asked for is in: `fence`, `atomicrmw`,
  `cmpxchg` (one CPU: a read and a write, with nothing in between that lets
  the VM run something else), `memmove`, bit counts, saturating and checked
  arithmetic, indirect calls with more than four arguments, constant
  expressions over addresses. Assembler text and WebAssembly intrinsics
  become sends that the host must implement.
- An atomic operation exposed an assumption of the temporary allocator: a
  result may share a slot with an operand that dies at the same instruction,
  because instructions read before they store. The atomic ones store what
  they read first. All 1,000 inputs differed until their results got slots
  of their own.
- The three functions that did not fit a frame fit now: the phis of an edge
  are assigned one at a time where the order allows, instead of all being
  pushed first.
- **The whole kernel as one module**: `llvm-link` joins the 498 files in two
  seconds, and what stays undefined is exactly the 48 symbols of the linker
  script. With rules for the order of sections and those symbols, 9,748 of
  9,751 functions become methods (4.8 MB of methods, 2 MiB of globals, about
  four minutes on two busy CPUs). The three refused use 128-bit integers or
  `llvm.bitreverse`. 316 methods have more literals than a released VM's JIT
  takes; one has more than the 255 of the project's VM branch.
  Numbers: [tools/kernel-bitcode](../tools/kernel-bitcode).
- **Every function of a whole kernel becomes a method.** 128-bit integers
  pass through arithmetic, `llvm.bitreverse` is left to the machine, and
  return addresses and label addresses read as zero. The linked Linux/Wasm
  kernel: 9,751 of 9,751 functions. The mainline kernel with `arch/pharo`
  that printed its first line this day: 6,193 of 6,193.
- Translating was slow for a silly reason: the selector of the method that
  emits an instruction was made into a Symbol for every instruction, a third
  of the time. On a quiet machine (4 CPUs, arm64) the whole Linux/Wasm
  kernel now reads in 6 s and translates in 31 s, the `arch/pharo` kernel in
  3 s and 15 s. The same run on the shared machine, under a load of 16, took
  five minutes; times from that machine say nothing.
- `scripts/save.sh` translates on a copy of the image and lets Pharo save
  it. The saved image starts in half a second with the program in it.
- The tool now downloads the project's own VM release. On the quiet machine:
  `mix_loop` 5,050 ns for 255 rounds, `struct_ptr` 250 ns with a positive
  and 247 ns with a negative balance, `func_ptr` 122 ns, `mul64` 74 ns on
  small values and 4,670 ns on values beyond 2^60.
- **Values used once are computed where they are used.** A value with one
  use in its own block never gets a temporary: its code is emitted at the
  use and it stays on the expression stack, and a comparison used by a
  branch sits right before the jump. On a quiet machine (4 CPUs, arm64, the
  project's VM), before and after measured in turn, minimum of five runs,
  two rounds: `mix_loop` with 255 rounds 4,950 to 5,050 ns before and 4,000
  to 4,200 ns after; `struct_ptr` 250 to 253 ns before and 237 to 240 ns
  after; `func_ptr` and `mul64` unchanged. Translating a whole kernel takes
  the same time and its methods are a tenth smaller (4.80 to 4.24 MB). The
  kernel-lib check, the tool's own tests and the boot of the `arch/pharo`
  kernel give the same results as before.
- One single run had shown `struct_ptr` 45% slower after the change. Five
  runs each, in turn, showed it was noise. A single run decides nothing,
  even on a quiet machine.
- The first version of the plan put phis on the stack as well, because the
  list of instructions that write no memory was also used as the list of
  instructions that may move. The tests never finished.
- **The method file.** A translated program is written to one file and
  loaded into Pharo's minimal image, which has no FFI and nothing of LLVM,
  by a loader that needs no compiler
  ([0016](decisions/0016-the-method-file.md)). In the first comparison,
  15,949 of the 17,000 calls of the kernel-lib check answered like the
  reference there: storing a 64-bit value beyond the SmallInteger range
  falls back to the FFI in Pharo, and nobody had noticed in the full image.
  The runtime got a store of its own for images without the FFI; then all
  17,000 agreed.
- **A function stops at the instruction that cannot be translated**, not
  as a whole ([0020](decisions/0020-stop-at-the-instruction-floating-point-waits.md)).
  A C library's `printf` holds floating point on a path that integers and
  strings never take, and it printed nothing as long as one such
  instruction cost the function. The first version put the stop after
  whatever the instruction's code had already emitted; the translator now
  checks for every instruction that nothing was emitted before it was
  refused, and two emitters that decided too late decide first. The kernel
  is as whole as before: 6,878 functions, none in part.
- A machine class kept the whole linear memory, 64 MiB for the kernel, and
  a saved image would have carried it. It keeps the bytes of the variables
  and where they go; the rest of the memory starts as zeros. A caller can
  also say where a program's data and function numbers start, which loading
  user programs needed.
- **A program that can be placed**
  ([0021](decisions/0021-programs-as-method-files.md)). With a setting of
  the module compiler the methods add a base, a variable of the running
  machine, to the address of every global they name, and the class lists
  the words of the initial data that hold such addresses. The method file
  got its kind 1 for such programs. The kernel is translated as before,
  and its method file did not change by a byte. The compiler's own list
  of used variables (`llvm.used`) is laid out like any other variable and
  so has its addresses listed too; that was left alone.
- **Shorter methods were worth more than cheaper operations.** Four changes
  to what is emitted, measured with a shell loop and a `grep` in busybox
  under the kernel: `llvm.memset` as stores or one copy of zeros, minimum and
  maximum as a comparison and a jump, 64-bit words compared in halves, and
  temporaries numbered by how often they are named. The last saves only
  bytes of bytecode, and did the most: `run_list` of the shell got below the
  size the JIT refuses. The loop takes 230 ms of CPU from 300 on arm64, 380
  from 550 on x86_64
  ([measurements](measurements.md#shorter-and-cheaper-code-from-the-translator)).
  - The large integers of the loop were thought to come from shifts by a
    variable amount. Asking the image who sent the failing shifts gave
    another answer: the loads of a 64-bit secret that musl's allocator
    compares. The change to the shifts was dropped, and the comparison
    changed.
  - Fitting more temporaries into the frame, so that fewer functions make an
    Array at every call, changed no time and was dropped.

## pharo-vm

Repository: <https://github.com/linux-pharo/pharo-vm>, a fork of
[pharo-project/pharo-vm](https://github.com/pharo-project/pharo-vm). The
changes are on its branch `linux-pharo`.

### 2026-12-31

- **Building upstream as documented failed** on Linux aarch64, for two
  reasons. The build downloads a VM to run the code generator, and the file
  it names for this platform (`PharoVM-10.3.2-b8793dd2-Linux-aarch64-bin.zip`
  in `cmake/vmmaker.cmake`) is not on the download server (HTTP 404). The
  newest prebuilt VM that is there is 10.2.1, and the image that generates
  the C code (a Pharo 14 snapshot) needs VM 10.3.9 or newer to create UUIDs;
  loading the sources stopped with "Cannot generate UUID". The missing
  download turned out to be known upstream already:
  [issue 1094](https://github.com/pharo-project/pharo-vm/issues/1094), open
  since August 2026.
- **Workaround:** pass the 10.2.1 VM with `-DGENERATE_PHARO_VM=`, prepare
  the generator image by hand (`-DGENERATE_VMMAKER=OFF`), and replace
  `ByteArray>>generateUUIDInPlace` in that image with one that fills in
  random bytes before loading the sources. The replacement exists only in
  the generator image; it is not part of the VM that gets built. The full
  command is in [design/vm-changes.md](design/vm-changes.md#building-the-vm).
- With that, upstream's default branch at commit `bba6d0e` built, and the
  resulting VM started a Pharo 14 image and evaluated expressions. Built with
  `-DBUILD_BUNDLE=OFF`, the VM does not find its plugins until the build
  directory is added to `LD_LIBRARY_PATH`.
- Confirmed in the sources: the generated C has `#define SistaVM 0`, so the
  "inlined primitive" form of bytecode 248 is rejected by the interpreter of
  a released VM, and the JIT rejects it in every configuration. The unused
  instruction sets the design wants to use are therefore really unused.
- **Measured the JIT literal limit** on the self-built upstream VM: the same
  loop takes about 48 ms in a method with 60 literals and about 225 ms with
  61. Past the limit a method is interpreted and runs about 4.6 times slower
  ([measurements](measurements.md#the-jit-literal-limit)).
- First change on the `linux-pharo` branch: raise the JIT literal limit from
  60 to 255 through the build options. It is one line, and the generated C
  differs in two lines.
- **Measured the change:** on the rebuilt VM, methods with 61, 103 and 253
  literals run the test loop in 47 to 49 ms instead of about 220 ms, the
  same as methods under the old limit. A method with 303 literals is still
  interpreted. The image starts and evaluates expressions as before.
  Upstream's tests (`VMMakerTests`) have not been run against it yet.
- **Published.** [linux-pharo/pharo-vm](https://github.com/linux-pharo/pharo-vm)
  was created as a fork of upstream, and the branch `linux-pharo` was pushed:
  one commit (`2892a77b8`) on top of upstream's head `bba6d0e`. The commit
  carries a `Co-Authored-By:` line, which upstream's own commits do not
  ([0007](decisions/0007-pharo-vm-fork-rebased-branch.md#open)).
- **Correction: `make` does not regenerate the C every time.** A second
  `make` on an untouched build finishes in two seconds. The generator runs
  again only when the generator image is newer than the generated C, for
  example after saving the image. It then stalls: the generator asks
  whether to regenerate files that are newer than the interpreter classes,
  and the headless image waits on a dialog. Reproduced on unmodified
  upstream by touching the image and running `make`: after 150 seconds the
  generator had used 7 seconds of CPU. The cause is that in Pharo 14
  `confirm:` signals a `ConfirmationRequest`, which the old
  `valueSupplyingAnswer:` wrapper in `PharoVMMaker` no longer answers.
- **Prepared a fix for upstream:** `PharoVMMaker` answers the confirmation
  itself, and `VMMaker` is unchanged. With the fix loaded into the same
  image, the same `make` regenerated and built in 7 minutes 47 seconds, and
  the VM started. A new test passes and upstream's Tonel order check passes
  (606 files). Not run: other platforms, the StackVM flavour, the full
  `VMMakerTests` suite.
- **Sent upstream.** The fix is
  [pull request 1272](https://github.com/pharo-project/pharo-vm/pull/1272).
  The aarch64 findings (10.x builds now exist on the server up to 10.2.1,
  the generator image needs 10.3.9, and the workaround) went to
  [issue 1094](https://github.com/pharo-project/pharo-vm/issues/1094) as a
  comment. Until the pull request is merged, the same commit is stacked on
  the `linux-pharo` branch so that rebuilding does not stall; it is dropped
  from the branch once upstream has it.
- **Added a workflow that builds the VM** (`.github/workflows/vm.yml` in
  this repository; the fork carries none). It builds a given revision of
  `linux-pharo/pharo-vm` on x86_64 and aarch64, starts an image with the
  result, runs upstream's Tonel order check and the tests named for the
  branch, and keeps the VM as an artifact. The aarch64 job uses the
  workaround above. Its steps were run locally on Linux aarch64 from an
  empty directory and passed in eight minutes.
- **The first run of that workflow failed on both platforms**, and the second
  passed. On aarch64 a machine that has never run Pharo lacks
  `~/.config/pharo/org.pharo.global-identifiers.ston`, so the image tried to
  create a UUID on its first start, before the UUID method could be replaced;
  the workflow now writes that file first. On x86_64 the revision built did
  not contain the test class the workflow named; a class that is missing
  from a revision is now reported and skipped.
- **First released VM.** The archives from the passing run, for x86_64 and
  aarch64, are the prerelease
  [linux-pharo-20270101-b383497](https://github.com/linux-pharo/pharo-vm/releases/tag/linux-pharo-20270101-b383497)
  of the fork, built from commit `b383497b9`. `versions.lock` records the
  commit and the tag. Releases are created by hand from a workflow run; the
  commands are at the top of the workflow file.
- **Sent upstream: start the VM from any directory.** On Linux the VM was
  linked with the run path `.`, which the loader resolves against the
  working directory, so the binary found its plugins only when started from
  its own directory or through the launcher script.
  [Pull request 1273](https://github.com/pharo-project/pharo-vm/pull/1273)
  sets the run path to `$ORIGIN`. Checked from an unrelated directory
  without `LD_LIBRARY_PATH`: the build tree, a copy of it, `make install`,
  the unpacked zip of `make package`, and a build with the bundle option.
- **Prepared for upstream: 64-bit masks under the JIT.** `bitAnd:`, `bitOr:`
  and `bitXor:` of a SmallInteger with a LargePositiveInteger that fits in
  64 bits skipped the interpreter primitive that handles this case and went
  to the LargeIntegers plugin. With the three JIT primitives falling back on
  the interpreter primitive, five million `i bitAnd: 2^64 - 1` take 67 ms
  instead of about 900 to 1,100 ms on the same machine; SmallInteger
  operands are unchanged, and a table of 153 operand pairs gives identical
  answers before and after. Sent as
  [pull request 1274](https://github.com/pharo-project/pharo-vm/pull/1274).
- **Asked upstream** whether the JIT literal limit may become a VM
  parameter, with the measurements above:
  [issue 1275](https://github.com/pharo-project/pharo-vm/issues/1275).
- **Second released VM.** Pull requests 1273 and 1274 are stacked on the
  `linux-pharo` branch until upstream merges them (commit `884efbed9`), and
  the VM built from it is the prerelease
  [linux-pharo-20270101-884efbe](https://github.com/linux-pharo/pharo-vm/releases/tag/linux-pharo-20270101-884efbe).
  It starts from any directory without `LD_LIBRARY_PATH`, and five million
  `i bitAnd: 2^64 - 1` take 71 ms with it. `versions.lock` names it.

### 2027-01-01

- **Tried inlining `+` of two variables in the JIT; not adopted.** Upstream
  inlines an addition only when one operand is a constant, on purpose. One
  condition lifted makes the existing code for two unknown operands run. On
  an idle Neoverse-V1 the gain is a tenth on a loop that only adds, nothing
  on the translated test loop (seven sends per iteration, two removed), and
  float additions get a few percent slower. Ordinary workloads, code
  compactions and start-up time do not move. The patch and the numbers are
  in [experiments/jit-inline-add.md](../experiments/jit-inline-add.md). It
  is neither on the branch nor proposed upstream; the next step is the VM's
  own instructions for memory access and arithmetic.
- **Tried compiling memory access in place in the JIT; not adopted as it
  is.** The JIT can compile the send of a `ByteArray` accessor as the
  access itself, with the send as the path for everything else: no new
  bytecode, nothing in the translator. Built for all sixteen accessors and
  measured on idle arm64 and x86_64 machines, the two VMs in turn. Answers
  are the same (5,075 cases, the 17,000 calls of `checks/kernel-lib`, the
  kernel's console). A load goes from 3.8 to 3.0 ns on a Neoverse-V1, a
  test function of twenty accesses gains 7 to 9%, and the kernel's part of
  the boot gets slower, because an access is 34 machine instructions where
  it was 2 and the code zone fills. The checks are the cost, not the send:
  a load was 42 instructions with the callee. The patch, the programs and
  the numbers are in
  [experiments/jit-inline-memory-access.md](../experiments/jit-inline-memory-access.md).
  What to build next is proposed in
  [decision 0019](decisions/0019-the-vm-knows-the-linear-memory.md): tell
  the VM which object the memory is.
- **The default code zone is small for the kernel.** Found on the way: with
  16 MB of machine code (`--codeSize=16m`) in place of the default 1 MB,
  the kernel's part of the boot takes 50 ms in place of 90 on arm64, and
  the translation before it one to two seconds longer. Not acted on.
- **The self-built VM starts the Pharo 15 images.** The VM built from the
  `linux-pharo` branch started both the full Pharo 15 image (build 394) and
  the minimal one, and evaluated expressions in each.
- **Big methods are compiled.** The JIT refused methods of more than 2,173
  bytes of bytecode because two fields were 16 bits wide, and half of the
  time of the shell went to the interpreter for them. With the fields
  widened, the shell loop is 1.9 to 2.2 times faster and `grep` 3.3 to 5.8
  times ([measurements](measurements.md#big-methods-compiled-by-the-jit)).
  It comes with a second commit that stands alone: a method the JIT cannot
  compile is remembered, where it was compiled again, in vain, at every
  call. Upstream's tests pass with both (9,819 on the branch). Both go to
  upstream.

## linux-pharo

Repository: <https://github.com/linux-pharo/linux-pharo> (this one)

### 2026-12-31

- Created, earlier than planned, to hold the documentation
  ([0010](decisions/0010-documentation-lives-here.md)). The design documents
  were written from the project's working notes, reorganized for readers who
  were not there; the decision records 0001 to 0005 and the llvm2pharo log
  entries were moved in.
- No build script, no `versions.lock`, no code yet.

### 2027-01-01

- **`build.sh` and `versions.lock`**: one script fetches the kernel fork,
  llvm2pharo, the VM and the image at the versions the file names, builds
  and boots, and checks the boot log for the lines of
  `tools/boot/expected-lines.txt`. On a rented machine that had nothing
  (16 arm64 cores) the whole of it took 99 seconds, 51 of them the kernel's
  build, and found every line up to "Run /sbin/init as init process".
- **The machine under the kernel was written before the kernel needed
  it.** `LPMachine` (`src/LinuxPharo-Machine`) gives tasks, interrupts, a
  clock, a timer, idling and stopping, and
  [checks/small-kernel](../checks/small-kernel) holds a kernel of 230 lines
  that is not Linux and asks for the same things, with 17 tests. When
  `arch/pharo` reached `rest_init`, Linux ran its kernel threads and its
  timer on it at the first attempt. Numbers:
  [measurements](measurements.md#the-machine-under-the-small-kernel).
  Found on the way:
  - The flag that enables interrupts costs the same kept in the image as
    kept in the kernel's memory (7.8 ns to save and restore), so it lives
    in the image, where the way interrupts are delivered can change
    without compiling the kernel again.
  - One process that swaps chains of contexts, instead of one process per
    task, works and is 13 times slower per switch (1,638 ns against 123).
  - A timer arrives up to 2 ms late: a process waiting on a `Delay` wakes
    only at the VM's heartbeat. Not solved; the kernel is to run with
    `HZ=100` and without a tick while idle.
  - Saving the image while the kernel runs, closing it and opening it
    again works: the kernel goes on, and its clock leaves out the time the
    image was closed.
- **`build.sh` boots with the small init.** Its boot step compiles
  [tools/user/init.c](../tools/user/init.c), packs it with `/dev/console`
  into an initramfs and hands that to the kernel; the expected lines now
  end with what the init prints. GitHub's runners, which start with
  nothing, pass on x86_64 and arm64 in about two minutes each (6,878
  functions, none stubbed; the kernel's build takes 66 to 69 seconds
  there).
- **A test that failed one run in four measured the wrong thing.** "An
  idle machine uses no CPU" read the CPU time of the whole VM from
  `/proc/self/stat` and now and then found 340 to 540 ms in two seconds
  instead of 50 to 180, on rented machines with 2, 4 and 16 cores, with and
  without the changes of the day. The time belonged to the VM's second
  thread, the heartbeat, which wakes every 2 ms whatever the image does.
  The rented machines run a sandbox (gVisor), and an image that only waits
  is charged 0 to 200 ms for that thread there in two seconds; on a Linux
  kernel the same thread takes 2 ms (from `schedstat`). The test now reads
  `/proc/thread-self/stat`, the thread that runs the image: 0 to 70 ms,
  once 130, in 44 runs. The CPU figures in
  [measurements](measurements.md#the-machine-under-the-small-kernel) are of
  the whole VM in that sandbox and include the heartbeat.
- **The kernel boots in the minimal image.** `tools/boot/run-image.sh`
  writes the translated kernel to a method file and loads it into Pharo's
  minimal image; `tools/boot/run.sh` boots the saved image. For the kernel
  that stops at the search for an init, the console is the same 45 lines
  as in the image that translated it, in five boots for each of two command
  lines. The image is 13.4 MB and prints its last line 0.12 to 0.13 s after
  the VM was started; the tool image needs 19 to 21 s, nearly all of it for
  translating. Running the kernel takes 0.09 s in both
  ([images.md](design/images.md#measured)).
  - The first attempt stopped in the loader: the kernel declares three
    functions that nothing defines, and the loader checks before running.
    The tool image had never said so, because they are never called. Both
    boots now name such functions before `start_kernel` is called.
  - The times of the first run were all the same to the millisecond: the
    output went through `grep`, which keeps its output back when it writes
    into a pipe.
  - The kernel that runs an init gets as far as `Run /init as init
    process` there, with the same lines, and stops: the image translates
    the init from bitcode when it is started, and the minimal image has no
    translator. Programs have to become method files too.
- **Programs are method files, and one class each**
  ([0021](decisions/0021-programs-as-method-files.md)). The image kept a
  class for every address the kernel had put a program's variables at, and a
  shell found busybox at a new address again and again: 2 to 3 s of
  translating each time. The methods of a program now take the addresses of
  its variables from the process, so one class serves all of them: the first
  `ls /` went from 2.7 s to 10 ms on arm64 and from 2.1 s to 14 ms on x86_64.
  The same change made the executable kind of the method file possible, and
  the minimal image now runs the init, the test programs and the busybox
  shell to `tests: 8 programs, 0 failed`
  ([images.md](design/images.md#an-init-and-a-shell-in-the-run-image)).
  - The first runs after the change showed the shell's loop 15% slower. They
    had been made on a busy machine: on quiet ones, 29 turns each, the
    ratio is 1.003 and 1.000
    ([measurements](measurements.md#programs-as-method-files)).
  - The loader named two classes of the translator. The run image does not
    hold them, and a kernel that was given an initramfs there stopped with
    an error of the image, not of the kernel. The classes are looked up by
    name now, and a test looks for such names.
  - The first version of the test function that reads pointers from the
    data read outside an array, which the reference and the translation
    lay out differently; 231 of 1,000 calls differed for a reason that
    had nothing to do with the change.
- **8 MB for machine code.** `tools/boot/run.sh` and `boot.sh` start the VM
  with `--codeSize=8m` (`CODE_SIZE` changes it). With the VM's 1.25 MB the
  kernel and a shell threw each other's methods out: `ls /` takes 10 ms
  from 34. Translating a kernel in the same image takes 5 to 8% longer, so
  the steps that only translate keep the default
  ([measurements](measurements.md#room-for-machine-code)).
- **The sizes of the VM and the kernel were measured one by one.** The
  concern was that defaults made for ordinary Pharo programs hold the kernel
  back. They do not, much: of eleven sizes three were changed, and
  `tools/boot/run.sh` gains 6 to 9% in a loop of the shell. Code gets 16 MB
  everywhere. Larger pieces of stack alone made translating up to three times
  slower, in the garbage collector, so they go only to the script that does
  not translate, together with more room for new objects. Counting first found
  more than the sizes did: on arm64 every send that meets many classes missed
  the VM's lookup cache, and the repair, one word, makes translating 1.7
  times as fast. The second find was an integer that changes: the JIT took it
  for an address. Both repairs are in the VM now
  ([measurements](measurements.md#the-sizes-of-the-vm-and-the-kernel)).
- **Two machines in one image reach each other.** `LPNetworkDevice` is the
  image's side of the kernel's new network device, and the package
  `VirtualSwitch`, which knows nothing of Linux, joins devices by a table of
  rules with counts. Two machines ping each other, and a megabyte sent with
  `nc` arrives with the same hash ([network.md](design/network.md)).
  - Two devices of a machine could both put the call that brings an interrupt
    into a running program: the VM's timer process moves the process it
    interrupts behind others of the same priority, in the middle of
    `interruptUserCode`. Found by reading, when the switch became a second
    frequent source of interrupts; not seen happening. One of them takes the
    user code now, and only that one puts the call.
  - `tools/user/busybox.sh` ended without a word when the last object it
    looked at was not bitcode.
- **The switch is a project of its own**,
  [mininet-pharo](https://github.com/linux-pharo/mininet-pharo), with its
  history. `versions.lock` names its commit, and the baseline's group
  `network` loads it. It also describes networks with cables that delay and
  lose frames; three Linux machines on two switches ping each other in one
  ([network.md](design/network.md#three-machines-two-switches)).
  - Its table tried one rule after the other: 24 us for a frame with 100 rules on
    x86-64 and 226 us with 1,000. It finds them in dictionaries now, one
    for each set of fields that rules look at: 1 to 2 us with either.
- **A Linux in the image and one in QEMU ping each other**, and a megabyte
  goes there and back over TCP, over a switch in the image and a cable that
  is UDP ([network.md](design/network.md#a-linux-in-qemu-on-the-same-switch)).
  The cable is that of [gns3-pharo](https://github.com/linux-pharo/gns3-pharo).
  - `nc` of Alpine's busybox goes on after the other side has closed, as long
    as its own input is open; the first tries waited for it for ever.

## linux

Repository: <https://github.com/linux-pharo/linux>, a fork of
[torvalds/linux](https://github.com/torvalds/linux). Branch `pharo-7.4`, on
the tag `v7.4`.

### 2027-01-01

- **The base is mainline**, not Linux/Wasm
  ([0015](decisions/0015-arch-pharo-starts-from-mainline.md)).
- **`arch/pharo` exists and the whole kernel compiles to bitcode.** 39 new
  files and two changed ones (`scripts/Makefile.clang`,
  `scripts/mod/mk_elfconfig.c`), about 1,000 lines with comments, for
  `tinyconfig` plus `printk`: 285 objects, no warning, 32 to 55 seconds on
  16 rented arm64 cores (about 4 minutes on the two local ones when they
  are idle). What was written and how it differs from the design:
  [kernel-port.md](design/kernel-port.md#as-built). Found while getting
  there:
  - Kbuild already knows how to live with objects that are bitcode, for
    LTO. Passing `-emit-llvm` through `CC_FLAGS_LTO` made the wrapper around
    clang of [tools/kernel-bitcode](../tools/kernel-bitcode) unnecessary.
  - `mk_elfconfig`, a host tool that reads `scripts/mod/empty.o`, rejects an
    object that is not ELF. Linux/Wasm patches it too.
  - asm-generic's `mmu_context.h` is for machines with an MMU
    (`nommu_context.h` is the other one), and its 32-bit `size_t` is
    `unsigned int` where clang's for this triple is `unsigned long`.
  - Which asm-generic headers have to be named in `generic-y` was found by
    naming all of them, building, and keeping the eight that the compiler
    had opened.
  - Nothing is linked, so a function that does not exist is not an error
    of the build. The kernel stops with its name when it is called.
- **The first `printk`: reached.** With llvm2pharo translating all 6,193
  functions (18 seconds) and `LPKernelMachine` of this repository as the
  host, `start_kernel` printed on Pharo's standard output:

  ```
  Linux version 7.4.0-dirty (linux@pharo) (Debian clang version 21.1.8 (...), Debian LLD 21.1.8) #1 Thu Dec 31 16:02:14 UTC 2026
  printk: legacy console [pharo0] enabled
  Zone ranges:
    Normal   [mem 0x0000000000000000-0x0000000003bfffff]
  Movable zone start for each node
  Early memory node ranges
    node   0: [mem 0x0000000000000000-0x0000000003bfffff]
  Initmem setup node 0 [mem 0x0000000000000000-0x0000000003bfffff]
  Kernel command line: console=pharo
  printk: log buffer data + meta data: 131072 + 409600 = 540672 bytes
  Dentry cache hash table entries: 8192 (order: 3, 32768 bytes, linear)
  Inode-cache hash table entries: 4096 (order: 2, 16384 bytes, linear)
  Built 1 zonelists, mobility grouping on.  Total pages: 15360
  mem auto-init: stack:all(zero), heap alloc:off, heap free:off
  SLUB: HWalign=32, Order=0-1, MinObjects=0, CPUs=1, Nodes=1
  NR_IRQS: 64
  clocksource: jiffies: mask: 0xffffffff max_cycles: 0xffffffff, max_idle_ns: 7645041785100000 ns
  pid_max: default: 32768 minimum: 301
  Mount-cache hash table entries: 1024 (order: 0, 4096 bytes, linear)
  Mountpoint-cache hash table entries: 1024 (order: 0, 4096 bytes, linear)
  VFS: Finished mounting rootfs on nullfs
  ```

  ("-dirty" because that run built a tree with uncommitted changes.) The
  whole run, from starting Pharo and translating to the last line, took 94
  seconds on a rented machine, on a released VM without the project's
  instructions.
- **Where it stopped, in order, and what got it past each:**

  | Stopped in | Why | Got past by |
  |---|---|---|
  | `setup_arch` > `memblock_add` | The translator had no `llvm.returnaddress` (34 functions use it, for `_RET_IP_`) | llvm2pharo answers 0 for return addresses and label addresses |
  | `start_kernel` > `parse_args` > `parameq` | A read far outside memory. `__start___param` had the address where the variables before it ended; the first entry, aligned, lay above it, so the kernel walked the table out of step | The table of sections aligns before every table that is walked as an array, as a linker aligns an output section |
  | `rest_init` > `set_cpus_allowed_ptr` | A call through a null function pointer: `copy_thread` was a stub that refused, and `rest_init` does not check | `copy_thread` and `__switch_to` written; they ask the host for a task |
  | `rest_init` > `kernel_clone` > `copy_thread` | `pharo_host_task_create` is not defined: the Pharo side of tasks was not connected yet | `LPKernelMachine` became a subclass of `LPMachine` (tasks, interrupts, clock, timer, idle); on the C side the interrupt flag moved into the image, and a clocksource, a one-shot clock event, `pharo_do_irq` and an idle that waits in the host were written |

  Everything between the banner and `rest_init` ran the first time it was
  reached: memblock, the page and slab allocators, the scheduler's
  initialization, timekeeping on jiffies, the VFS caches, mounting the
  root.
- **To the end of the initcalls: reached**, on the first run with tasks,
  interrupts and the timer connected. After the lines above:

  ```
  clocksource: pharo: mask: 0xffffffffffffffff max_cycles: 0x1cd42e4dffb, max_idle_ns: 881590591483 ns
  ...
  Memory: 59920K/61440K available (0K kernel code, 443K rwdata, 64K rodata, 12K init, 154K bss, 1308K reserved, 0K cma-reserved)
  clocksource: Switched to clocksource pharo
  workingset: timestamp_bits=30 (anon: 25) max_order=14 bucket_order=0 (anon: 0)
  Warning: unable to open an initial console.
  VFS: Failed to pivot into new rootfs
  Freeing unused kernel image (initmem) memory: 12K
  This architecture does not have kernel memory protection.
  Run /sbin/init as init process
  Run /etc/init as init process
  Run /bin/init as init process
  Run /bin/sh as init process
  Kernel panic - not syncing: No working init found.  Try passing init= option to kernel. See Linux Documentation/admin-guide/init.rst for guidance.
  ```

  The panic is the end this stage was planned to have: there is no root
  file system and no init yet. A panic notifier hands the message to the
  image, so the run ends there instead of in the kernel's endless loop.
  Kernel threads (`kernel_init`, `kthreadd`) are Pharo processes; the
  switch between them, the timer interrupt and idling all went through
  `LPMachine`. "0K kernel code" is right: code is not in memory.
- [tools/boot](../tools/boot) holds the scripts: build a kernel, boot a
  built one, and do both on a machine that has nothing yet.
- **An initramfs and a terminal.** Three commits: the tick (`HZ_100`,
  `NO_HZ_IDLE`), an initrd that the image hands over, and a tty driver
  behind the console. Each was built and booted on its own (6,309, 6,343
  and 6,612 functions, none stubbed, no warning). With an archive that
  holds `/dev/console` and a file called `/init`, "Warning: unable to open
  an initial console." is gone and the kernel reaches "Run /init as init
  process". What was built is in
  [kernel-port.md](design/kernel-port.md#as-built). Found on the way:
  - The kernel's built-in initramfs is an assembler file that includes
    the archive. With the borrowed triple the assembler does not accept
    its section directive, and an object has to be bitcode anyway, so
    `usr/Makefile` leaves it out: the third generic file touched.
  - `/dev/console` is not the console that `printk` writes to. It opens
    the terminal that the registered console names, so a console without
    a tty driver gives init no standard output.
- **A small init runs: reached**, on the first boot that had both halves.
  Four commits on the kernel side: room for a user program's `pt_regs` in
  every task, the system call entry (`pharo_syscall()`, the generic table
  with `ARCH_HAS_SYSCALL_WRAPPER`, `GENERIC_ENTRY`), signal frames, and
  the loader of executables, which has no parser and asks the image. On
  the image side `LPProgramLoader` reads bitcode, translates it for the
  address the kernel allocated, and `LPUserProgram` passes system calls
  on. 6,878 functions, none stubbed, built in 53 s and booted in 22 s on
  16 rented arm64 cores. The output is in
  [user-space.md](design/user-space.md); it ends in "Attempted to kill
  init!", because the program exits. Found on the way:
  - A class method called `compiler` cannot be loaded: it replaces what
    the system asks a class for when it compiles the class's methods.
  - `tinyconfig` turns off the loader although it defaults to on, so
    `arch/pharo/configs/tiny.config` names it.
- **`printf` from a C library**, the same day. musl 1.2.6 got a port with
  no assembly (16 new files and one line in `configure`), builds as
  bitcode, and a `hello` that calls `printf` with conversions printed as
  `/init`. Found on the way:
  - `printf` stopped the machine although nothing printed a floating point
    number: one load of a `long double` in `printf_core` made the
    translator replace the whole function. The translator now stops at the
    instruction instead of at the function.
  - A static link cannot be imitated by joining all of `libc.a`: the
    cancellation code would replace the weak system call wrapper that
    programs without threads use. [tools/user/link.py](../tools/user/link.py)
    takes members the way a linker does.
  - `libc.a` holds members of the same name (`clone.o`, `free.o`,
    `realloc.o`), so it cannot be unpacked with `ar x`.
  - clang refuses `-mlong-double-64` for the borrowed triple, so `long
    double` stays 128 bits wide and `double` alone will not be enough for
    `%f`.
- **One boot shows both programs.** The small init ends by calling
  `execve` for `/hello`, the first second `execve` in a process, and
  `build.sh` builds the C library and packs both. `versions.lock` names the
  commit of [musl-pharo](https://github.com/linux-pharo/musl-pharo), and
  the boot workflow expects the line that `hello` prints. On 16 rented
  arm64 cores `./build.sh` took 131 s from an empty directory.
- **Signals, `setjmp`, `vfork`, and the shell of busybox** (2027-01-01).
  In this order, each with a program in
  [tools/user](../tools/user) that the boot now runs:
  - Signal handlers ran as designed the first time a program installed
    one. A program that only waited for an alarm waited for ever:
    `tinyconfig` turns off `CONFIG_POSIX_TIMERS`, and `alarm()` then does
    nothing without saying so. The small configuration of `arch/pharo`
    names it now, with `CONFIG_PROC_FS` and `CONFIG_BINFMT_SCRIPT`.
  - A loop without system calls is ended by an alarm: the image puts a
    call on top of the program, and `pharo_user_interrupt()` takes the
    interrupt and sets up the signal on the way out.
  - `setjmp` and `longjmp` are C in the library and two functions of the
    image, which remembers a context's place and contents and puts them
    back.
  - `vfork`: `copy_thread()` asks the image for a task with a copy of the
    program's calls. The child may even return from the function that
    called `vfork`; it must not change what the parent keeps in memory
    there. `posix_spawn` works through the same clone.
  - busybox 1.38.0 builds unchanged against musl: 620 functions, of which
    14 hold floating point and stop there if they get to it. The
    translator needed four small things for it: arrays of variable
    length, `llvm.stacksave` and `llvm.stackrestore`, `llvm.fshr`, and an
    inline assembly that holds only a comment, which busybox uses to hide
    a pointer from the optimizer and which stopped every applet at its
    first line.
  - The shell, `hush`, ran a script as a child of `/tests` (the kernel
    starts `/bin/sh` for its first line), with a pipe and command
    substitution, and then took commands typed at its prompt. `ls /proc`
    printed the kernel's files: the stage "A busybox shell" of
    [plan.md](design/plan.md) is reached. One boot runs eight programs
    and ends with "tests: 8 programs, 0 failed".
  - `./build.sh` from an empty directory on 16 rented arm64 cores: 180 s
    (the kernel 57 s, the C library 10 s, busybox 20 s, the rest fetching,
    translating and the boot), every expected line found.
- **Three pull requests to upstream were sent again** from this
  organization's fork of the VM. They had been opened from the maintainer's
  personal fork, where branches of this project do not belong. The commits
  are the same: 1272 is now
  [1276](https://github.com/pharo-project/pharo-vm/pull/1276), 1273 is
  [1277](https://github.com/pharo-project/pharo-vm/pull/1277), 1274 is
  [1278](https://github.com/pharo-project/pharo-vm/pull/1278). Entries
  above keep the old numbers; the old pages point to the new ones.
- **More features of the kernel, all measured at once** (2027-01-01).
  Eleven fragments of configuration, all of them together, and the options
  x86-64 uses by default were each built, translated and booted
  ([experiments/kernel-features](../experiments/kernel-features)). The
  expectation was a list of missing things for each. The kernel with all
  fragments (16,359 functions) and the one with the options of x86-64
  (24,986) both boot, and answer 20 of 21 questions, ext4 and TCP among
  them. What had to be repaired was in `arch/pharo` (six commits), and the
  one repair that was hard to see was the timer: with high resolution
  timers nothing armed it again after its interrupt. The table and a
  recommendation are in
  [kernel-features.md](design/kernel-features.md).
- **Memory is copied in blocks** (2027-01-01). The kernel and the C library
  ran the byte loops of their generic `memcpy`, `memmove` and `memset`.
  Both now leave the three functions undefined and the machine answers
  them with the VM's block copy
  ([kernel-port.md](design/kernel-port.md#copying-memory)). The concern was
  short copies: half of the calls a shell loop makes copy nothing or one
  byte. They cost no more than before. What did cost more was Pharo's
  `from:to:put:` for short fills, which is why short runs of zeros are
  copied from a constant.
  [Measurements](measurements.md#copying-in-blocks).
- **A network device**, `kernel/net.c`: `eth0`, whose frames the image
  carries ([network.md](design/network.md)). Frames that had arrived while
  the device was down were first handed over in the middle of opening it,
  when the kernel does not send yet, so the answers to them were dropped.
  They are thrown away now, as on other devices.
- **A kernel compiled inside** (2027-01-01). TinyCC 0.9.27, unchanged, runs as
  a program of the kernel in the image and compiles Linux 2.4.26
  ([tools/tinycc](../tools/tinycc)); the result has the same bytes as one made
  outside and starts on an emulated PC, where its first program was compiled
  inside as well. It took three changes of llvm2pharo:
  - Values of `float` and `double` are carried, as bits. A compiler needs no
    arithmetic for the constants it copies.
  - The first `struct` hung it. Of `x ? 1 << (x - 1) : 0` clang makes a shift
    by 2^32 - 1 whose result nobody uses, and Pharo's `bitShift:` tries to
    compute it. The kernel has no such place that is reached; the amount is
    now kept below the width of the type.
  - Small integers leave the literals of methods that have too many, which
    made it almost three times as fast
    ([measurements](measurements.md#a-kernel-compiled-inside)).
  - Two things looked like errors here and were not. TinyCC built on arm64
    writes wrong instructions unless plain `char` is signed, so the
    reference was wrong first. And TinyCC defines `__linux__` for what it
    compiles only if that was defined when it was compiled itself.
- **A program that fails ends alone** (2027-01-01). Since every process has a
  memory of its own, a wild pointer was an error in the image, and that
  error stopped the whole machine. It is a `SIGSEGV` now, with a handler if
  the program has one and "Segmentation fault" and 139 in the shell if not
  ([user-space.md](design/user-space.md#errors-in-a-programs-code)). It
  costs a working program nothing, because the error was always signalled;
  what is new is who is asked when it arrives. The null pointer is not
  noticed: address 0 is a byte like any other.
- **Decision 0019 is rewritten** (2027-01-01). One memory registered with
  the VM was built and measured and is given up: there is a memory for
  every process now, and the machine code takes it from the receiver
  ([0019](decisions/0019-the-vm-knows-the-linear-memory.md)).
- **Guests on the real CPU** (2027-01-02). The kernel has a `/dev/kvm` that
  passes the host's on ([0029](decisions/0029-dev-kvm-is-the-hosts.md)), and
  a program of 300 lines starts an x86_64 Linux with it, the same source
  inside and outside. Since the memory of a program is an object whose bytes
  lie in the host's process, KVM could be given their address; what was
  missing was that the object begins at the beginning of a page, which the VM
  cannot be asked for ([kvm.md](design/kvm.md#memory)). `errno` cannot be
  read after a call in a thread of Pharo's FFI, because the VM overwrites it
  each time; the system calls are made without the C library now.
- **A program is read once** (2027-01-02). Every `execve` read the whole file,
  copied it into the image and hashed it, to find a class that was there
  already: for `/bin/true` of busybox that was five sixths of its life. The
  plan was to hash less. What was built asks before reading: the kernel names
  the file by its inode, size and ctime, and the image says whether it knows
  it ([user-space.md](design/user-space.md#a-file-that-was-started-before)).
  A ctime moves once per tick, so a file written in the present tick is read
  again. Starting an old program would be a silent mistake, so a program of
  the boot writes one program over another in every way a file can change,
  and starts it each time.
- **A computer with its parts** (2027-01-02). The kernel starts from a disk
  that is a file of the host, to `login:`; `reboot` is another start with the
  same disk ([computer.md](design/computer.md),
  [0031](decisions/0031-a-computer-with-its-parts.md)). The driver for the
  disk is small and synchronous and not `virtio-blk`, as planned. The first
  start from it failed: without an initrd there was no `/dev` and no `/root`
  to mount anything on. Every other kernel carries a small archive with
  them, which is an assembler file, and this one is bitcode only.
  `/dev/kvm` no longer has to be asked for.
