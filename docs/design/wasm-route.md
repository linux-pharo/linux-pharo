# The WebAssembly route

Compile C to wasm32 with clang, and translate the wasm binary to Pharo
methods. This was the project's first plan and is **not the main line**
([decision 0001](../decisions/0001-read-llvm-ir-not-wasm.md)). It is kept
for one job: the reference that translations are checked against. It was
also the fallback in case the translator could not do the kernel's layout.
The translator can, so the fallback is not needed
([translation.md](translation.md#layout-the-translator-as-linker)).

Statements with a link were read in the linked source; "tried" refers to
[measurements](../measurements.md#clang-webassembly-and-llvm-ir). The rest is
design and not verified. Only the reference exists; no reader of wasm was
written.

## Why it is not the main line

Another machine's instructions would sit between C and Pharo. Types and
value ranges are gone by then, so every addition has to be wrapped. And
clang has already nested the control flow into wasm's blocks and loops, which
the translator would undo again to get the jumps that Sista V1 can express
directly.

## As the reference

The same C, compiled for the same triple, linked to a wasm binary and run by
node. Pointer and `long` sizes and struct layout are identical to what the
translator sees, which a native build would not give. Return values are
compared, and the contents of linear memory after a call are meant to be.
Pharo never reads the wasm.

```sh
clang --target=wasm32-unknown-unknown -O2 -nostdlib -c t.c -o t.o
wasm-ld --no-entry --export-all t.o -o t.wasm
llvm-objdump -d t.wasm
```

## As the fallback

Two steps, taken in this order if the translator's own layout of the kernel
does not work out ([translation.md](translation.md#layout-the-translator-as-linker)):

1. **Layout only.** Link the kernel with wasm-ld and take the data sections
   and the symbol addresses from the result. Code is still translated from
   LLVM IR; only the addresses of globals and the numbers of functions follow
   what wasm-ld decided.
2. **The kernel from wasm.** Keep the back half of the translator (blocks and
   values to Sista V1) and put a wasm reader in front of it. The IR route
   stays for small programs.

There is nothing to fall back to after this.

## Verified

- In wasm, code and data live in separate spaces and a function's "address"
  is only its index. The call stack is not visible from linear memory.
  Locals whose address is taken live on a second stack in linear memory,
  whose top is a global (the stack pointer). Variable arguments are placed
  by the caller in a buffer passed as the last argument
  ([BasicCABI.md](https://github.com/WebAssembly/tool-conventions/blob/main/BasicCABI.md)).
- LLVM's wasm target allows leaf functions a red zone of 128 bytes below the
  stack pointer
  ([WebAssemblyFrameLowering.h](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Target/WebAssembly/WebAssemblyFrameLowering.h)).
- Position-independent code receives the bases of its memory and table as
  `__memory_base` and `__table_base`
  ([DynamicLinking.md](https://github.com/WebAssembly/tool-conventions/blob/main/DynamicLinking.md)).
- Linux/Wasm builds the kernel for wasm32 and boots it to a shell, with a
  wasm-ld patched to read linker scripts ([prior-art.md](prior-art.md#how-linuxwasm-is-built)).
- Tried: unmodified clang and wasm-ld turn a loop over a linked list, a call
  through a function pointer and a 64-bit multiplication into `block`,
  `loop`, `br_if`, `i32.load`, `call_indirect` and `i64.mul`.

## How wasm would map to Sista V1

| WebAssembly | Encoding |
|---|---|
| `local.get`, `local.set`, `local.tee` | Push and store a temporary |
| `i32.const` | The push-integer bytecode |
| `i32.add`, `i32.sub`, `i32.mul`, `i64.*` | Wrap at the width, every time |
| `i32.load`, `i32.store` and relatives | The memory primitives; the constant offset in the instruction is folded in |
| `block`, `loop`, `br`, `br_if`, `if` | Labels and jumps: the head of a `loop` is a backward target, the end of a `block` a forward one. Values that cross a label move into temporaries |
| `br_table` | A compare tree |
| `call` | A send to self |
| `call_indirect` | Index the table (an `Array`), then `perform:` |
| `global.get`, `global.set` | Receiver variables, the stack pointer among them |
| `memory.copy`, `memory.fill` | Block-copy primitives |
| Imports | Methods of the Pharo side |

What clang has already done for the reader: function pointers are table
indices, `goto` and loops are nested blocks, struct layout and variable
arguments are offsets and buffers in linear memory.

What stays hard:

- 64-bit arithmetic: keep it, or first run a pass that splits it into 32-bit
  pairs
  ([binaryen's I64ToI32Lowering](https://github.com/WebAssembly/binaryen/blob/main/src/passes/I64ToI32Lowering.cpp),
  whose opening comment says it does not preserve all of wasm's semantics).
- `setjmp` and `longjmp` do not exist in wasm; Linux/Wasm's musl makes
  `setjmp` do nothing and `longjmp` abort.
- If an interrupt handler runs on another process, it must not step on the
  red zone of the interrupted function, so it needs a stack area of its own.

## Stages, if it is ever needed

| Stage | Work |
|---|---|
| One function | A wasm reader and a minimal instruction set: 32-bit arithmetic, locals, loads and stores, `block`, `loop`, `br`, `br_if`, `if`, `call`, `return` |
| Part of `lib/` | `call_indirect`, `br_table`, 64-bit, globals, bulk memory |
| The whole kernel | Build `vmlinux` the way Linux/Wasm does and put it through the reader |

With the translator's back half already there, only the reader is new; the
first two stages are expected to fit in a week.

## Risks

- It depends on a patched wasm-ld and on the LLVM version it is based on.
- Stack-shaped wasm code has to be turned back into a table of blocks and
  values.
- There is no type or range information, so every addition is wrapped.

## What would remain

A wasm reader would be useful by itself: it would run existing wasm
binaries, for which no source is at hand, as Pharo methods.

## Not verified

- Whether wasm-ld's `--save-temps`
  ([Options.td](https://github.com/llvm/llvm-project/blob/main/lld/wasm/Options.td))
  writes out the merged bitcode. If it does, layout and code could come from
  the same link.
- Whether an unmodified wasm-ld can link the kernel.
- Whether clang's lowering of `setjmp` and `longjmp` to wasm exception
  instructions is usable for the kernel and for user space.
