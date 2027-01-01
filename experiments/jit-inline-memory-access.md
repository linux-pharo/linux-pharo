# Compiling a ByteArray access in place in the JIT: measured, not adopted as it is

Translated code reads and writes the kernel's memory with the accessors of
`ByteArray` (`uint32AtOffset:`, `uint8AtOffset:put:` and the others). Each
is a send to a method whose primitive (601 to 608 to read, 616 to 623 to
write) the JIT compiles into the method itself. So an access is a call, the
check that the receiver is what the send site saw last time, and then the
primitive's own checks.

`jit-inline-memory-access.patch` makes the JIT compile such a send as the
access itself. When it compiles a send, it looks the selector up in
`ByteArray`. If the method found has one of those primitives, the machine
code first tests, on the spot, that the receiver is a `ByteArray`, that the
offset is a SmallInteger inside it and, for a write, that the value is a
SmallInteger that fits the width and the receiver is not read-only; then it
reads or writes. In every other case it does the send, as before. This is
how the JIT already treats `+` with a constant.

Nothing else changes: no new bytecode, no change to the translator, and the
interpreter is not touched. The patch applies to pharo-vm at `884efbed9`
(the `linux-pharo` branch on 2027-01-01): one new package with three
methods, one line in `StackToRegisterMappingCogit>>genSend:numArgs:`, two
lines in the baseline.

Two limits keep a method compilable. An access in place is about fifty of
the JIT's abstract instructions where a send is a handful, the JIT allots
them from the number of bytecodes before it compiles (15 per bytecode
byte), and it stops the VM when they run out. It also refuses a method
whose machine code is over 64 KB. So the access is compiled in place only
while the allotment of the bytecodes that follow is intact and the method
is still small; otherwise the send is compiled.

## What was measured

Two VMs built from the same sources, without ("before") and with the patch
("after"), on two rented machines that were otherwise idle: arm64
(Neoverse-V1) and x86_64 (the model is not shown to the guest; its numbers
vary more between runs). Every program ran on both VMs in turn, twice.
Times are the minimum of five runs and, of the two rounds, the smaller.

### Answers

- 5,075 lines of answers of all sixteen accessors (sizes around every
  boundary, offsets outside, values that do not fit, receivers of other
  classes, a read-only receiver) are the same on both VMs, except 98 lines
  that are all `uint16AtOffset:put:`. There the VM before answers the
  receiver, and the VM after answers the value, as the interpreter and the
  other fifteen accessors do. That is a mistake in the JIT's primitive 618
  that the access in place does not have. The same on both machines.
- `checks/kernel-lib`: 17,000 of 17,000 calls answer what the reference
  answers, on both VMs, on both machines.
- The kernel boots to the same console output on both VMs, line for line.
- The JIT refuses the same 36 of the kernel's 6,242 functions on both VMs
  (35 of them have more than 2,175 bytes of bytecode, the size from which
  it does not try). So the two limits above do what they are for.

### One access

Nanoseconds for one access: a loop of twenty million accesses of a 4 KiB
`ByteArray`, less the same loop without the access.

| Access | arm64 before | arm64 after | x86_64 before | x86_64 after |
|---|---|---|---|---|
| read 8 bits, unsigned | 3.3 | 2.6 | 2.3 | 1.6 |
| read 16 bits, unsigned | 3.7 | 3.0 | 2.0 | 1.6 |
| read 32 bits, unsigned | 3.8 | 3.0 | 2.2 | 1.6 |
| read 32 bits, signed | 3.8 | 3.0 | 2.2 | 1.6 |
| read 64 bits, signed | 4.2 | 3.4 | 2.8 | 1.6 |
| write 8 bits, unsigned | 5.4 | 4.6 | 1.4 | 1.1 |
| write 16 bits, signed | 5.7 | 4.8 | 1.7 | 1.1 |
| write 32 bits, unsigned | 5.5 | 4.8 | 1.4 | 1.1 |
| write 64 bits, signed | 5.9 | 4.7 | 1.4 | 1.1 |
| read 32 bits, each offset read from memory | 4.3 | 3.5 | 1.1 | 0.9 |
| read 32 bits and write them elsewhere | 8.8 | 7.4 | 4.2 | 3.3 |
| read 32 bits, receiver of a subclass of `ByteArray` | 4.0 | 4.7 | 2.8 | 2.8 |

An access is a fifth to a quarter faster, about 0.7 ns on the arm64
machine. A receiver that is not a `ByteArray` pays for the tests that fail
and then for the send: 0.7 ns more on arm64, and on x86_64 0.8 ns more
in the loop that reads each offset from memory (1.4 becomes 2.2).

Why not more: the machine code shows it (read on arm64, in the code the two
VMs wrote for the same method). Before, a 32-bit read is 42 instructions:
2 at the send site, 6 for the check at the entry of the method, 34 in the
primitive, with a call and a return. After, it is 34 instructions in a
row; a write is 42. The call was never the expensive part. The checks are:
is the receiver an object, of which class, how many bytes does it have (the
size is in one of two places), is the offset a SmallInteger, is it inside.
An access in place has to make the same checks, because any object can be
the receiver.

### Translated code

`scripts/breakdown.sh` of llvm2pharo, nanoseconds, both rounds.

| | arm64 before | arm64 after | x86_64 before | x86_64 after |
|---|---|---|---|---|
| loop with one 32-bit load | 4.75, 4.79 | 4.16, 4.15 | 3.35, 3.47 | 2.52, 2.50 |
| loop with one 32-bit store | 6.03, 5.96 | 5.08, 5.06 | 3.18, 2.94 | 2.75, 2.78 |
| `struct_ptr` (20 accesses), per call | 194, 193 | 180, 180 | 113, 125 | 105, 103 |
| `mix_loop`, 255 rounds (no access), per call | 4249, 4082 | 4242, 4310 | 3124, 3521 | 3458, 3304 |

`struct_ptr` gains 7% on arm64 and about 9% on x86_64.

The 17,000 calls of `checks/kernel-lib`, repeated twelve times in one
image: the best pass takes 276 and 281 ms before, 275 and 282 ms after
(arm64, two rounds each); on x86_64 319 and 309 ms before, 299 and 324 ms
after. No difference; most of that time is the call into the translated
function, not memory access.

### The kernel's boot

Time from the call of `start_kernel` to the panic for want of an init
(tinyconfig, 6,242 functions), with the VM's own counters for that stretch.
The first two lines are the VM as it starts by default; the last two give
the machine code 16 MB with `--codeSize=16m`. Both rounds are shown.

| arm64 | Kernel, ms | Code compactions | Time in the JIT, ms |
|---|---|---|---|
| before | 91, 85 | 14, 14 | 55, 53 |
| after | 227, 201 | 54, 48 | 171, 148 |
| before, 16 MB | 51, 49 | 0, 0 | 28, 28 |
| after, 16 MB | 61, 62 | 0, 0 | 37, 38 |

| x86_64 | Kernel, ms | Code compactions | Time in the JIT, ms |
|---|---|---|---|
| before | 75, 73 | 9, 10 | 44, 40 |
| after | 121, 137 | 25, 29 | 85, 100 |
| before, 16 MB | 47, 46 | 0, 0 | 27, 26 |
| after, 16 MB | 56, 54 | 0, 0 | 37, 36 |

The boot is slower after the patch: more than twice as slow with the
default code zone, a fifth slower with a large one. The boot runs most
functions once or twice, so it is made of compiling, and the patch makes
the JIT write an order of magnitude more code for every access. In the
default zone of little more than 1 MB that code pushes other methods out,
and they are compiled again when they are called.

Two things show here that have nothing to do with the patch:

- The default code zone is too small for this kernel even before the
  patch: a 16 MB zone nearly halves the kernel's part of the boot.
- With the 16 MB zone the translation before the boot takes one to two
  seconds longer (18.5 and 20.3 s become 21.4 and 21.5 s on arm64, 11.6
  and 11.3 s become 13.0 and 12.2 s on x86_64). Not looked into; a guess is
  that installing a method makes the VM look through all the machine code.

### A selector that many classes answer

Sending `uint32AtOffset:` from one place to receivers of many classes
(`nil`, an integer, a string and so on, each failing) before the loops are
first run makes every access in those loops cost 37 ns on the arm64 VM
before the patch, ten times the usual. After the patch it is 3.0 ns as
always, because the loop no longer sends. On x86_64 the effect is small
(2.9 ns against 2.2). Why arm64 pays so much was not looked into; nothing
in the kernel or the translator sends these selectors to many classes
today.

## Reading

- The gain is real and small: 0.7 ns of 3.8 for a load, 7 to 9% for a
  function that is mostly loads and stores, nothing that shows in
  `checks/kernel-lib`.
- The price is machine code: 34 instructions at every access where there
  were 2. A kernel has thousands of accesses, and the code zone holds
  1 MB by default and 16 MB at most.
- The checks are what an access costs, and a send site cannot drop them
  for a receiver it knows nothing about. To get an access down to a few
  instructions, the VM has to know the memory: which object it is and how
  large. That is what the instruction set proposed in
  docs/design/vm-changes.md assumed ("registered in a fixed slot known to
  the VM"), and it can be had without new instructions too. That was built
  and measured next, and not taken: what it gave and why it does not fit is
  in
  [decision 0019](../docs/decisions/0019-the-vm-knows-the-linear-memory.md).

So the patch is not on the `linux-pharo` branch. What it showed is kept:
the place in the JIT, the fallback to the send, the two limits, and the
programs that compare two VMs.

## How to repeat it

Build the VM twice from `884efbed9`, once with the patch. The programs are
in this directory:

- `memory-access/mem-read.st`, `memory-access/mem-all.st` and
  `memory-access/mem-read-probes-first.st` (the selector that many classes
  answer): evaluate each
  with both VMs (`pharo --headless Pharo.image eval "$(cat FILE)"`), in
  turn, twice. Lines that start with `bench` are times in microseconds for
  twenty million iterations; all other lines are answers and must be equal
  between the VMs apart from `uint16AtOffset:put:`.
- `memory-access/boot-stats.st`: `tools/boot/boot.st` with the VM's
  counters printed before `start_kernel` and after the kernel stops. Run it
  the way `tools/boot/boot.sh` runs `boot.st`.
- `memory-access/jit-refusals.st`: translates the kernel and asks the VM,
  with primitive 216, about a copy of every method. A copy is a new object,
  so the answer has bit 8 set whenever the JIT took the method; 1 alone
  means that it refused.
