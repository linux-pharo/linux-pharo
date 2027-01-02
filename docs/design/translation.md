# From LLVM IR to Pharo methods

How the kernel's C becomes Sista V1 methods. The translator is
[llvm2pharo](https://github.com/linux-pharo/llvm2pharo); its README says what
it covers today. The properties of the target machine are in
[machine.md](machine.md).

The translator exists and translates the whole kernel (7,480 functions) and
the programs that run on it, among them busybox and TinyCC. Where this page
describes something that is not built, it says so.

## The routes that were considered

| Route | Standing | In its favour | First running function | Largest risk |
|---|---|---|---|---|
| Read LLVM IR in Pharo and translate it | **Main line, built** | Nothing but the program sits between C and Pharo. Types and debug information survive, which leaves a path to stepping through C lines in the Pharo debugger. The tool works for any input that stays inside the kernel's subset of IR | Done | The translator must also do a linker's work (done) |
| [Add a Pharo target to LLVM and clang](llvm-backend-route.md) | Not decided | Pharo becomes a real compilation target (`--target=pharo`) | Weeks | Time runs out inside LLVM's plumbing; a fork of LLVM to carry; the result is close to a copy of the WebAssembly backend |
| [Compile to WebAssembly, translate wasm](wasm-route.md) | Reference and fallback only | The kernel-to-wasm half exists (Linux/Wasm) | Two or three days | Depends on a patched wasm-ld; translates another machine's code; types and ranges are gone, and control flow that clang nested for wasm has to be un-nested again |

Not taken at all: translating RISC-V machine code (that is emulation:
privilege state and indirect jumps must be imitated), and translating C
source to Smalltalk source (needs our own GNU C front end, and Smalltalk
source has no `goto`).

Decisions: [0001](../decisions/0001-read-llvm-ir-not-wasm.md),
[0002](../decisions/0002-llvm-backend-later.md),
[0005](../decisions/0005-borrow-the-wasm32-triple.md).

## Verified starting points

About LLVM:

- Textual IR has no compatibility promise. Bitcode does: the current LLVM
  loads any bitcode since 3.0. The C API is "best effort" stable
  ([DeveloperPolicy.md](https://github.com/llvm/llvm-project/blob/main/llvm/docs/DeveloperPolicy.md),
  "IR Backwards Compatibility" and "C API Changes"). The reverse does not
  hold: an older libLLVM does not read newer bitcode, so the reader must be
  at least as new as the compiler that wrote the file.
- The C API can parse bitcode, walk functions, blocks and instructions, give
  opcodes and operands, list the incoming edges of a phi, give initializers
  and section names of globals, and answer layout questions such as
  `LLVMOffsetOfElement` and `LLVMABISizeOfType`
  ([Core.h](https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm-c/Core.h),
  [BitReader.h](https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm-c/BitReader.h),
  [Target.h](https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm-c/Target.h)).
- LLVM has passes that remove phi nodes (`reg2mem`) and turn `switch` into
  branches (`lower-switch`)
  ([Passes.md](https://github.com/llvm/llvm-project/blob/main/llvm/docs/Passes.md)).
- Tried: libLLVM can be called from Pharo over the FFI; clang's wasm32 IR at
  `-O2` consists of blocks and branches, phi nodes, opaque pointers and
  `getelementptr` already reduced to byte offsets; `reg2mem` and `llvm-link`
  work as expected on it.

About the kernel:

- The kernel is built with `-fno-strict-overflow`, `-fno-strict-aliasing`
  and `-fno-delete-null-pointer-checks`
  ([Makefile](https://github.com/torvalds/linux/blob/master/Makefile)). The
  translator's test inputs are compiled the same way, so that the tests see
  the C dialect the kernel is written in.
- The clang target comes from a per-architecture table, and an architecture
  missing from the table is an error
  ([scripts/Makefile.clang](https://github.com/torvalds/linux/blob/master/scripts/Makefile.clang)).
  `arch/pharo` needs a line there.
- `EXPORT_SYMBOL` creates a `.export_symbol` section with a file-scope
  assembler statement
  ([export.h](https://github.com/torvalds/linux/blob/master/include/linux/export.h)).
  In IR this appears as module-level inline assembly.
- An unmodified clang 21 compiles the whole kernel to bitcode for the
  borrowed triple ([kernel-port.md](kernel-port.md#building)).

Existing tools that run LLVM bitcode on another VM, or use LLVM from Pharo,
are listed in [prior-art.md](prior-art.md#c-on-another-vm).

## Shape of the tool

The tool is written in Pharo, so that a method can be created and run in the
same image while developing. It has a front and a back.

1. **Read.** libLLVM, through the FFI, into plain Pharo objects: per
   function, a table of blocks and values. (Exists.) Another reader, for
   example for wasm or for the output of an LLVM backend, would produce the
   same objects.
2. **Analyze.** Per function: live ranges of values, depth of the expression
   stack, the set of callees; choose how to deal with the method limits.
3. **Assemble.** One method per function, with `OCIRBuilder`, added to a
   class. Where `OCIRBuilder` cannot emit what is needed, bytes are assembled
   directly. (Exists.)
4. **Lay out.** Place globals in linear memory, fill in initial values that
   are addresses, number the functions. (Exists.)
5. **Write** a method file for the run image ([images.md](images.md)), or
   save the image. (Exists.)

Two things about `OCIRBuilder`:

- `OCIRBuilder` jump labels are single-use; a block with several
  predecessors announces its label once per incoming branch. That is still
  enough for arbitrary control flow.
- `OCIRBuilder>>pushLiteral:` puts almost every integer into the literal
  frame. For a method that would be over the JIT's limit of literals (255 on
  the project's VM) the tool pushes them with the push-integer bytecode
  instead, and only there: one of the first 32 literals is pushed by one
  byte, a number in the bytecode by two or four.

## Lowering to Sista V1

This encoding runs on a released VM. It is the only one there is. A second
one, for a VM with instructions of the project's own, is a plan
([vm-changes.md](vm-changes.md#choosing-the-encoding)).

All functions of a program are instance methods of one class. The instance
holds linear memory and the top of the in-memory stack in instance variables,
which are pushed with one-byte instructions.

| C-level thing | Encoding |
|---|---|
| A value | A temporary. Values whose live ranges do not overlap share one |
| A constant | A literal; in a method with too many of them, the push-integer bytecode, widened with Extend B |
| 32-bit add, subtract | `+` or `-`, then `bitAnd: 16rFFFFFFFF` |
| 32-bit multiply | Multiply 16-bit halves, so that no large integer appears |
| Bit operations, shifts | `bitAnd:`, `bitOr:`, `bitXor:`, `bitShift:`; a left shift is masked before or wrapped after |
| Signed compare, divide, right shift | Convert values at or above 2^31 to negative first. Between operations a 32-bit value is unsigned |
| 64-bit operations | Operate on SmallIntegers and wrap only when the result left the range; beyond 2^60, large integers take over. (Wrapping every result with a 64-bit mask was measured to be slow even for small values) |
| Memory access | `mem uint32AtOffset:` and its siblings |
| Branches | Labels and jumps. A conditional jump is forward only, so a conditional backward branch is a conditional forward jump over an unconditional backward one. The expression stack is empty at labels |
| `switch` | A tree of comparisons |
| A call | A send to self; one selector per function |
| A call through a function pointer | Index a table (an `Array`) with the function's number, then `perform:` |
| Block copy, fill | `replaceFrom:to:with:startingAt:` and similar primitives |
| "Cannot happen", and an instruction that cannot be translated | Raise a Pharo exception when the program gets there ([decision 0020](../decisions/0020-stop-at-the-instruction-floating-point-waits.md)) |
| A service asked of the host | A send to a method of the Pharo side ([kernel-port.md](kernel-port.md#what-the-kernel-asks-of-pharo)) |

### LLVM IR instructions

| LLVM IR | Encoding |
|---|---|
| Blocks and `br` | Labels and jumps, in the order of the control-flow graph. No restructuring |
| `phi` | Copy the value on each incoming edge before the jump: push all incoming values, then store them in reverse order, so that a phi that reads another phi still sees the value from before the jump. This works in the current tool; removing phi nodes with `reg2mem` first turned out to be unnecessary |
| SSA values | Temporaries, shared by graph colouring of live ranges |
| `add`, `sub`, `mul` | Wrap at the type's width. Operations flagged `nsw` or `nuw` can skip the wrap |
| `icmp`, signed divide and shift | Signed forms convert the upper half of the range to negative first |
| `zext`, `sext`, `trunc` | Nothing, convert to negative, `bitAnd:` |
| `load`, `store` | The memory primitive of the type's width |
| `getelementptr` | Constant offsets are added by the tool (libLLVM answers the layout questions); variable indices are multiplied and added |
| `alloca` | A temporary when the address does not escape. Otherwise a slot on a stack inside linear memory, whose top is a receiver variable |
| `call` | A send to self |
| `switch` | A compare tree (or `lower-switch` first) |
| `select` | A conditional jump |
| Intrinsics (`llvm.memcpy`, `llvm.memset`, `llvm.ctlz`, `llvm.bswap`, overflow-checking arithmetic) | A block-copy primitive or a small method |
| `atomicrmw`, `cmpxchg` | Plain reads and writes; there is one CPU |
| `unreachable` | Raise a Pharo exception |
| A declared external function | A method of the Pharo side |
| Globals | Placed in linear memory with their initial values; values that are addresses are filled in after placement |
| Module-level inline assembly | Skipped when it only creates a section; read when it carries something needed |

### The hard parts of C

| C feature | Approach | Status |
|---|---|---|
| Function pointers | In IR a function's name is the value. The tool numbers functions and writes the numbers wherever data holds a function's address | Works in the first test functions |
| `goto`, loops | Blocks and branches, emitted as they are | Tried with a two-entry loop |
| Computed `goto` | IR's `indirectbr`: number the blocks and jump with a compare tree | Not built. The function stops when it gets there |
| Struct layout, bit-fields | clang reduces them to offsets; the rest is asked of libLLVM | The IR shape was checked |
| Variable arguments | The caller places the extra arguments on the in-memory stack and passes their address; `llvm.va_start` answers it. For wasm32, clang lowers `va_arg` to pointer arithmetic before emitting IR ([`EmitVAArg`](https://github.com/llvm/llvm-project/blob/main/clang/lib/CodeGen/Targets/WebAssembly.cpp)) | Works: `printk` and `printf` |
| Inline assembly | The borrowed triple accepts no machine code, so the headers of `arch/pharo` use asm-generic and C only | Works for the whole kernel |
| `volatile` | `load volatile` and `store volatile` are one primitive call each | Works |
| Atomics | One CPU: a read and a write, with nothing between them that lets the VM change processes | Works |
| `setjmp`, `longjmp` | Not used by generic kernel code. For user space the image remembers a context and puts it back | Works ([user-space.md](user-space.md#the-c-library)) |
| Floating point | See [Floating point](#floating-point) | Works for `float` and `double` |

## Floating point

A `float` or a `double` is the integer its bits make, everywhere but where
something is computed: loads, stores, calls, `select`, `phi` and constants are
those of integers, and a value keeps its bits whatever they are. Each
arithmetic instruction, comparison, conversion and intrinsic is a send to the
machine, which makes a Pharo `Float` of the bits and turns the result back.
Code without floating point is translated into the same methods as before.

The results are those of the processor underneath, to the bit. What the VM's
primitives do not give is computed in Pharo: division by zero, the choice of
a NaN operand (the compiled primitives may swap the operands of an addition),
and, with integers and one rounding, the fused multiply-add, the remainder
and the conversion of large integers. There are no rounding modes but to the
nearest, and no exception flags.

For the wasm32 triple a `long double` is 128 bits wide. The C library and the
programs are compiled with `-Xclang -mlong-double-64`, which makes it a
`double`; the driver's own `-mlong-double-64` is refused for this target, and
the C library's `<float.h>` follows the compiler.

## Thread-local variables

The address of a `_Thread_local` variable is the machine's `threadPointer`, an
instance variable, plus a distance that is the same for every thread: one
addition. The variables lie right below the pointer, in one piece whose size
is rounded up to its alignment ("variant II" of the ELF documents). What each
thread's piece starts with is laid out with the other variables, after them.
The C library finds it by three symbols that the program declares and the
translator defines, as a linker script would: `__tls_start`, `__tls_end`, and
`__tls_align`, whose address is the alignment.

## Atomic operations

`atomicrmw` and `cmpxchg` are a load, a computation and a store. They are
atomic because one thread runs at a time and the VM changes to another
process only where a method is entered or at a backward jump, and there is
neither in between. Two limits: values beyond 2^60, whose arithmetic enters
methods, and a VM that runs Smalltalk on several processors.

## Staying inside the method limits

The limits are listed in [machine.md](machine.md#method-limits).

| Limit | What the tool does beyond it |
|---|---|
| 63 temporaries, frame of 56 | Spill values into a temp vector: one instruction per access, index up to 255 |
| 15 arguments | Nothing yet: such a function cannot be loaded. The kernel has none |
| 255 literals for the JIT (60 on a released VM) | Push constants directly to save literals. A function still over the limit is left to the interpreter (works, slowly) |
| 17,465 bytes of bytecode for the JIT (2,173 on a released VM) | Leave the function to the interpreter. This concerns one function of the kernel with networking |

Values share temporaries: liveness is computed per block, each value gets one
interval of positions, and a linear scan hands out slots. The limit that
bites first is the frame (56 slots for temporaries and expression stack
together), so 40 slots are method temporaries and the rest, up to 256, live
in a temp vector, which the method makes at every call. Of the 11,693
functions of the kernel with networking, 61 need the vector.

Slots are numbered by how often the code names them: the bytecodes for the
first temporaries are one byte, for the others two, for the temp vector
three, and a method whose bytecode is too long is left to the interpreter
([measured](../measurements.md#shorter-and-cheaper-code-from-the-translator)).

## What building it changed

Each is in the
[log](../log.md#llvm2pharo) with what was seen.

- **Block order matters.** Blocks are emitted in reverse postorder, not in
  the order of the bitcode. A block that could only be reached by a backward
  jump ran wrongly on the VM; with reverse postorder a loop is entered by
  falling into it, as in methods the Smalltalk compiler makes.
- **`OCIRBuilder` labels are single-use.** `jumpAheadTarget:` resolves one
  pending jump and `jumpBackTo:` consumes one announced target, so a block
  entered by several branches announces itself once per branch.
- **Constants are literals, unless there are too many.**
  `OCIRBuilder>>pushLiteral:` puts every integer except a few special ones
  in the literal frame. A method with more than 255 literals is generated
  again with an encoder of the tool's own, which pushes integers of up to 16
  bits with the push-integer bytecode. For TinyCC's tokenizer that made the
  difference between the interpreter and the JIT
  ([measured](../measurements.md#a-kernel-compiled-inside)).
- **Variable arguments** follow the wasm32 C ABI at the level of the IR: the
  caller writes the undeclared arguments to the in-memory stack (each at its
  alignment, in slots of at least 4 bytes), passes their address as one more
  argument, and `va_start` stores that address.
- **Globals start at 64 KiB.** Kernel code treats an address below the page
  size as a pointer that cannot be followed.
- **libLLVM's C API differs between versions** where the IR classes changed:
  LLVM 22 moved the case values of a `switch` out of its operands. The reader
  asks the library's version.
- **Kernel files compile for the wasm32 triple with an unpatched clang** when
  `EXPORT_SYMBOL` is switched off and `-fms-extensions` is on; the assembler
  and linker patches of Linux/Wasm are not needed to get bitcode.

## Layout: the translator as linker

The kernel relies on its linker script: it places the initcall tables, the
exception table and the init-only sections, and defines symbols for where
each begins and ends. On this route no linker runs, so the translator does
that work: it reads the section name of every global, places the globals in
linear memory in the order given by a table kept in `arch/pharo`, creates the
boundary symbols, and fills in initial values that are addresses.

This works: the kernel boots with this layout. The table is described in
[kernel-port.md](kernel-port.md#the-table-of-sections). The ways out that
were planned, with wasm-ld, were not needed
([wasm-route.md](wasm-route.md#as-the-fallback)).

A new LLVM release can add instructions to the IR. Because libLLVM does the
reading, what the tool has to follow is only the encoding of new
instructions, and the reader must be at least as new as the compiler.

Not translated: floating point of other widths than 32 and 64 bits, vector
types, loads and stores of 128-bit integers, `indirectbr`, and a few odd
widths and intrinsics
([kernel-features.md](kernel-features.md#everything-kconfig-offers)). The
tool reports them by name.

## Checking the translation

- The reference is the same C compiled for the same triple to a wasm binary
  and run by node. Pointer and `long` sizes and struct layout match exactly,
  which a native build would not give.
- Compared: return values, for 1,000 generated inputs per function (random
  values mixed with boundary values). Planned and not done yet: comparing
  the contents of linear memory after the call.
- The inputs must stay within defined behaviour, or be compiled with the
  kernel's flags that define it. A first set of inputs caused a signed
  overflow; reference and translation agreed with each other but not with a
  native build ([log](../log.md#llvm2pharo)).
- If a second route is ever implemented, the same function translated both
  ways is compared method against method.
- For the kernel as a whole: every boot is checked for the lines of
  [expected-lines.txt](../../tools/boot/expected-lines.txt), and TinyCC,
  which runs on it, has to write the same bytes as outside
  ([tools/tinycc](../../tools/tinycc)).

## Useful without the kernel

These parts can be used for other things: the binding that reads bitcode from
Pharo; the back half
that turns blocks and values into Sista V1, which any other reader can feed;
a way to call small freestanding C functions as Pharo methods; and the
measurements.
