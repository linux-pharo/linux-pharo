# The Pharo VM as a machine

What the Pharo VM offers to a C program that treats it as its processor:
instructions, limits, integers, memory, stacks, scheduling. The numbers on
this page describe the released VM; what the project adds is in
[vm-changes.md](vm-changes.md).

Source links: the bytecode set is specified in the class comment of
[`EncoderForSistaV1`](https://github.com/pharo-project/pharo/blob/Pharo14/src/Kernel-BytecodeEncoders/EncoderForSistaV1.class.st);
the method header in the class comment of
[`CompiledCode`](https://github.com/pharo-project/pharo/blob/Pharo14/src/Kernel-CodeModel/CompiledCode.class.st);
VM classes are in
[`smalltalksrc/VMMaker`](https://github.com/pharo-project/pharo-vm/tree/pharo-12/smalltalksrc/VMMaker)
of pharo-vm. "Tried" means tried on the development machine; see
[measurements](../measurements.md).

## Instructions

Verified, from the `EncoderForSistaV1` class comment:

- Sista V1 is a stack machine. It pushes and stores receiver variables,
  literals, temporaries and constants. An integer can be pushed directly, and
  the prefix bytecode "Extend B" widens it.
- `+ - < > <= >= = ~= * / \\ bitShift: // bitAnd: bitOr:` are one-byte
  special sends. Other sends name a selector in the literal frame. A special
  send is not necessarily compiled inline: see
  [Primitives, plugins and the JIT](#primitives-plugins-and-the-jit).
- Jumps: unconditional, forward or backward; pop-and-jump on true or false,
  **forward only** (bytecodes 238 and 239 require Extend B >= 0). Distances
  are widened with Extend B. The class comment describes the set as one that
  "lifts limits on the number of literals and branch distances".
- One instruction reads or writes a slot of a "temp vector" (an array held in
  a temporary), with an index up to 255.
- Bytecode 248 has a form for "inlined primitives" (operations without a send
  and without checks), divided into sets. Set 0 is the Sista "unsafe
  operations", set 1 is reserved for Lowcode, "other numbers are not used".
  The comment says these bytecodes "are not used in the default Pharo
  runtime".
- There is no jump through a table, no jump to a computed address, no
  instruction that reads raw memory, and no arithmetic that wraps at 32 bits.

Tried:

- `OCIRBuilder`, Pharo's assembler for bytecode, can build a method with a
  backward loop directly (`jumpBackTarget:`, `jumpBackTo:`, `jumpAheadTo:if:`,
  `jumpAheadTarget:`). One hundred million iterations gave the right answer.
- A loop with two entry points, which cannot be written as nested loops
  without rewriting it, was built the same way and gave the right answers at
  JIT speed. A conditional backward jump is written as a conditional forward
  jump over an unconditional backward jump.

Consequences for C (not verified beyond the two experiments):

- `goto` and loops map to jumps directly, so the translator emits bytecode
  and never goes through Smalltalk source, which has no `goto`. LLVM's
  control-flow graph can be emitted block by block; nothing has to be
  restructured into nested loops, unlike for WebAssembly.
- `switch` becomes a tree of comparisons.

## Method limits

| Limit | Value | Verified where |
|---|---|---|
| Arguments | 15 | 4 bits in the method header; `MaxNumArgs := 15` in the VM's `CoInterpreter` |
| Temporaries, arguments included | 63 | 6 bits in the method header |
| Frame: temporaries plus expression stack | 56, or 16 for a small frame | `CompiledCode fullFrameSize` and `smallFrameSize`, evaluated in the image |
| Literals | 32,767 | 15 bits in the method header |
| Literals in a method that the JIT will compile | 60 by default; 255 on the project's VM | `MaxLiteralCountForCompile` in `Cogit`, checked in `CoInterpreter>>methodWithHeaderShouldBeCogged:`; the step in run time between 60 and 61 literals was [measured](../measurements.md#the-jit-literal-limit) |
| Size of the machine code of one method | 65,535 bytes; 1 MB on the project's VM | `MaxMethodSize := (2 raisedTo: 16) - 1` in `CogMethod class>>initialize` |
| Bytecode of a method that the JIT will compile | 2,173 bytes; 17,465 on the project's VM | [measurements](../measurements.md#big-methods-compiled-by-the-jit) |

The tight limits for translated C are the two of the JIT: literals and
bytecode. Each function that a C function calls costs one literal (its
selector). A function over a limit runs in the interpreter: correct, but
slow. Of the 9,751 functions of the Linux/Wasm kernel, 316 have more than 60
literals and one has more than 255
([tools/kernel-bitcode](../../tools/kernel-bitcode)). None exceeds the frame,
because a function with many locals keeps the rest in a temp vector.

## Integers

Tried:

- `SmallInteger maxVal` is 2^60 - 1 in a 64-bit image: SmallIntegers are
  61-bit signed values and are not heap objects.
- A loop over temporaries with two additions, a comparison, a 32-bit mask and
  a backward jump costs about 5 ns per iteration.
- A 32-bit multiplication whose product needs more than 60 bits costs about
  500 ns, because the product is a `LargePositiveInteger`, a heap object.
- `bitAnd:` with a 64-bit mask costs about 205 ns even when the receiver is
  small, because the mask itself is a large integer and the operation leaves
  the fast path. This was found by the translator's first measurements.

What the translator does with this:

- Every 32-bit value fits a SmallInteger, so 32-bit addition and subtraction
  are an operation followed by `bitAnd: 16rFFFFFFFF`.
- 32-bit multiplication stays inside SmallIntegers by multiplying 16-bit
  halves, at several times the instructions.
- 64-bit values at or above 2^60 become large integers. Results stay
  correct; only those operations are slow. Small 64-bit values (times, file
  offsets, sizes) stay fast. The translator keeps a 64-bit value in one
  signed integer. Whether large ones should become pairs of 32-bit halves is
  open.

## Memory

Verified:

- `ByteArray` has primitives that read 8, 16, 32 and 64 bits at a byte
  offset (primitives 600 to 614) and write them (615 to 629). In the image,
  `ByteArray>>uint32AtOffset:` is `<primitive: 605>`. `ExternalAddress`, for
  memory outside the object heap, has the same family at 630 to 659.
- The JIT has code generators for these primitives (for example
  `genPrimitiveLoadUInt32FromBytes` in the primitive table of
  [`Cogit`](https://github.com/pharo-project/pharo-vm/blob/pharo-12/smalltalksrc/VMMaker/Cogit.class.st));
  the interpreter's table is in
  [`StackInterpreter`](https://github.com/pharo-project/pharo-vm/blob/pharo-12/smalltalksrc/VMMaker/StackInterpreter.class.st).
- Tried: an offset outside the array (negative, or past the end) and a value
  too wide for the field both fail with `PrimitiveFailed`. A 256 MiB
  `ByteArray` can be allocated and pinned so that the garbage collector does
  not move it.
- Tried: a 32-bit read or write costs about 10 ns including the loop around
  it; through `ExternalAddress` slightly more.

Not verified:

- The linear memory of the kernel should be a `ByteArray` rather than
  external memory. Saving the image then saves the kernel's memory with it,
  so a kernel could be stopped and resumed; external memory is not part of
  an image.
- The failure on out-of-range offsets is a free address check: it ends a
  program that uses a wild pointer
  ([user-space.md](user-space.md#errors-in-a-programs-code)). This part is
  built. Address 0 is inside the `ByteArray`, so a read through a NULL
  pointer is not noticed.
- One primitive call per memory access is the floor of the speed on a
  released VM. Ways to make it cheaper were measured and not taken
  ([decision 0019](../decisions/0019-the-vm-knows-the-linear-memory.md)).

## Contexts and processes

Verified:

- A stack frame is an object (a context), and a `Process` owns a chain of
  them. The image has `Process>>copyStack` (a new process with a copy of the
  chain), `Process>>signalException:` (inject an exception into a suspended
  process) and `Continuation`.
- Waiting and waking are semaphore primitives (85 signal, 86 wait, 87
  resume, 88 suspend).
- Tried: two processes handing control to each other through semaphores take
  about 0.5 microseconds per round trip.

One kernel task is one `Process`. The task's C call stack is that process's
context chain, and `switch_to` is "signal the next task's semaphore, wait on
mine". This is the shape LKL uses with host threads
([prior-art.md](prior-art.md#hosted-kernels-compared)), and it is built
([kernel-port.md](kernel-port.md#tasks)).

## Scheduling and interrupts

Verified, in `StackInterpreter`:

- The VM checks for pending events at backward jumps and at method entry,
  through the stack-limit check (`ifBackwardsCheckForEvents:`,
  `checkForEventsMayContextSwitch:`). A heartbeat timer rewrites the limit so
  that the next check is taken (`forceInterruptCheckFromHeartbeat`).
- The clock is primitive 240 (UTC microseconds). Primitive 242 asks the VM to
  signal a semaphore at a given time; the VM has one such timer semaphore,
  and in the image `DelayMicrosecondTicker` uses it.
- Tried: priorities go up to 80, ordinary processes run at 40, and
  `Smalltalk vm processPreemptionYields` is true: a preempted process goes to
  the back of the queue of its priority.

How the kernel uses this ([kernel-port.md](kernel-port.md#interrupts)):

- An interrupt is "a higher-priority process is woken by a semaphore". The
  running task stops at its next backward jump or call. This is the property
  the WebAssembly port could not have.
- Because Pharo's `Delay` owns the timer semaphore, the kernel's timer goes
  through `Delay` instead of calling primitive 242 itself.
- With `processPreemptionYields` true, two runnable processes of the same
  priority change order after a preemption. Kernel tasks therefore sit at a
  priority of their own, and exactly one of them is runnable at any time.
- The VM runs Smalltalk code on one thread, so `arch/pharo` is single-CPU.
  The VM's
  [README](https://github.com/pharo-project/pharo-vm/blob/pharo-12/README.md)
  says that blocking FFI calls can be moved to other threads. How this is to
  change is in the [plan](plan.md#one-pharo-on-a-large-machine).

## Exceptions and non-local return

Verified: the VM has primitives for unwinding and for finding handlers (195
find the next unwind context, 196 terminate up to a context, 197 find the
next handler context; 198 and 199 mark unwind and handler methods).

C's `setjmp` and `longjmp` are built by remembering a context and putting it
back ([user-space.md](user-space.md#the-c-library)). Neither works in the
WebAssembly port.

`vfork` and `fork` are built too. Tried first on a stand-in for the kernel
([experiments/fork-copy](../../experiments/fork-copy)): the "returns twice"
of `vfork` and of `fork` by copying the parent's chain of contexts into a
child process. Parent and child both return through the copy, 1,001 calls
deep, with methods the JIT had compiled. `Process>>copyStack` and
`Context>>copyTo:` are not enough for it: they copy the contexts and share
what the contexts point to, and a translated function with many values
keeps some of them in an Array
([decision 0018](../decisions/0018-fork-without-an-mmu.md#what-was-tried)).

## Primitives, plugins and the JIT

Verified:

- Besides numbered primitives there are named primitives in plugins and an
  FFI built on libffi (pharo-vm README).
- `perform:` (primitive 83) and block evaluation (207) have JIT code
  generators (the primitive table in `Cogit`).
- The VM has a baseline JIT that translates bytecode methods "using a simple
  abstract interpretation approach to reduce memory pressure (fewer
  loads/stores)" (README).

- The JIT compiles `+`, `-`, `bitAnd:` and `bitOr:` inline only when one
  operand is a constant SmallInteger. Between two variables they are sends,
  and `*`, `bitShift:`, `//` and `bitXor:` always are
  (`StackToRegisterMappingCogit>>genSpecialSelectorArithmetic` and the
  bytecode table of that class in pharo-vm; the machine code of a translated
  method shows the same). An inlined operation costs about 0.7 ns, such a
  send 1.7 to 2.7 ns, a load or store through a primitive 4.4 to 5.1 ns, an
  operation on a large integer 120 to 700 ns
  ([performance.md](performance.md#what-one-operation-costs)).

Not verified:

- Files, standard output and sockets are used through the image's own
  classes (`File`, `Stdio`) and their primitives.
- Slow code is a method over a limit of the JIT, arithmetic that reaches
  large integers, and writes to variables outside a block.
- Whether the JIT accepts methods in which values remain on the expression
  stack at a jump target is unknown. The translator keeps the stack empty at
  labels. If the JIT refuses a method, the interpreter still runs it.
