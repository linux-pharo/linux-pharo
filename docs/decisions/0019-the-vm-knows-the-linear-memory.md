# 0019 Memory access: the VM knows which object is the memory

- Date: 2027-01-01
- Status: Working plan, option 3 is built and measured next
- Decided by: two independent reviews that agreed (the maintainer delegates
  choices of this kind to them), after the first way of making memory
  access faster was built and measured
  ([experiment](../../experiments/jit-inline-memory-access.md))

## Context

Loads and stores are about a quarter of the instructions of the kernel as
it is translated: 34,986 loads and 21,767 stores among the 237,752
instructions of a tinyconfig build's bitcode (counted in the file, not
while it runs). Each is a send of an accessor of `ByteArray`
(`uint32AtOffset:` and the others) to the kernel's linear memory: 3.8 ns
for a 32-bit load and 5.5 ns for a store on a Neoverse-V1, 2.2 and 1.4 ns
on the x86_64 machine that was measured.
[0006](0006-change-the-vm-too.md) decided to change the VM for speed, and
[vm-changes.md](../design/vm-changes.md) planned memory access as new
instructions in an unused set of bytecode 248.

What was built first is smaller: the JIT compiles the send of such an
accessor as the access itself, with the send as the path for every case
the access cannot handle. No new bytecode, no change to the translator,
and the same methods run on a released VM. It was built and measured on
two machines:

- An access is a fifth to a quarter faster (a 32-bit load: 3.8 to 3.0 ns
  on arm64, 2.2 to 1.6 ns on x86_64). `struct_ptr`, a test function of
  twenty accesses, gains 7 to 9%. The 17,000 calls of `checks/kernel-lib`
  take the same time.
- The answers are the same (5,075 lines of cases, the 17,000 calls, the
  kernel's console), except that one mistake of the JIT's own primitive is
  not repeated.
- The machine code of an access grows from 2 instructions to 34 (a load)
  or 42 (a store). The kernel's part of the boot, which is mostly
  compiling, takes more than twice as long with the default code zone
  (arm64: 0.09 to 0.2 s) and a fifth longer with a 16 MB zone (50 to
  61 ms).

The reason for the small gain is in the machine code. A load was 42
instructions before, counting the callee, and is 34 in place. The send
was never the cost; the checks are. Any object can be the receiver, so
the code must find out that it is an object, of which class, how large
(the size is in one of two places), and only then compare the offset. As
long as the memory is "some `ByteArray`", every access pays for finding
that out again.

So the question of this record is not where the access is encoded. It is
whether the VM is told which object the memory is.

## Options

### 1. Leave memory access as it is

A send and a primitive. Nothing to maintain.

- **Cost:** 3.8 and 5.5 ns per load and store stay, in code where they are
  every fourth instruction.

### 2. Compile the accessor sends in place, for any ByteArray

What was built
([experiment](../../experiments/jit-inline-memory-access.md)): three
methods in a package of our own and one line in an upstream method.

- **Gain:** measured, above. A fifth to a quarter per access.
- **Cost:** 34 to 42 instructions of machine code per access; a slower
  boot unless the code zone is enlarged; receivers of other classes pay
  0.7 ns more per send of these selectors. A send site compiled before
  `ByteArray`'s method is replaced keeps the access, the way the JIT's
  arithmetic relies on `SmallInteger`'s methods.

### 3. The same sends, and the memory registered with the VM

The image tells the VM once which object is the linear memory: a pinned
`ByteArray`, checked at that moment, kept in VM variables together with
its size. The JIT compiles the accessor sends as in option 2, but the
access in place tests only that the receiver *is* that object, that the
offset is a SmallInteger, and that it is below the registered size. Any
other receiver, and everything else that fails, takes the send.

- **Gain:** not measured. Counted by hand, a load is about 13 instructions
  in place of 34. If time follows the count as it did from 42 to 34, a
  load is somewhere near 1.5 ns on the arm64 machine. The machine code per
  access is a third of option 2's.
- **Cost:** a primitive to register the memory, two variables in the VM,
  and their upkeep: the object must stay where it is (it is pinned) and
  alive (the VM holds it), and the variables must be cleared when an image
  is loaded, so that the image registers again at startup. That reaches
  into upstream classes in a few more places than option 2 does. The
  translator and the methods do not change, and they run on a released VM
  as they are; only the registration is skipped there.
- **Limit:** one memory per VM. A second machine in the same image (the
  tests of llvm2pharo create many) runs at the speed of option 1 or 2.
  The interpreter is not faster: functions the JIT refuses (36 of the
  tinyconfig kernel's 6,242) and code that runs once stay as they are.

### 4. New instructions, and the memory registered with the VM

The plan in [vm-changes.md](../design/vm-changes.md#proposed-instruction-set):
loads and stores as instructions of set 2 of bytecode 248, in the
interpreter and in the JIT, against the registered memory.

- **Gain:** not measured. The instruction names the memory, so the test
  that the receiver is the memory goes too, and the interpreter gains as
  well as the JIT.
- **Cost:** everything option 3 needs, and: the instructions in the
  interpreter and the JIT, a second encoding in the translator and in the
  method file ([0016](0016-the-method-file.md) keeps the portable encoding
  always there), and methods that a released VM cannot run.

## Decision

**Option 3**, as the next thing to build and measure; option 2 is not
published by itself.

- Option 2 answered its question. It works, it is safe, and it buys a
  fifth, because it has to rediscover the memory at every access. Its
  code is what option 3 starts from: the place in the JIT, the send as the
  path for everything else, the limits that keep a method compilable, and
  the programs that compare two VMs.
- Option 3 removes what the measurement showed to be the cost, and keeps
  what made option 2 cheap to carry: one encoding, nothing in the
  translator, the same methods on every VM.
- Option 4 is where to go if the test that the receiver is the memory
  still shows after option 3, or if the interpreter's speed turns out to
  matter. Option 3's registration is the first half of it.

Adopt option 3 if, measured as option 2 was (both machines, the two VMs in
turn): a 32-bit load is at most half of today's, the answers are the same,
`checks/kernel-lib` passes, and the kernel's part of the boot is not
slower than today's at the default code zone.

It is measured before it is made safe: first a registration that does
not yet follow the object when it moves or is saved, to see the time of a
load and of the boot. The fast path is measured in two places. In place of
the send, about 13 instructions stand at every access; judged by what
option 2 did to the boot, that may already be too much for the default code
zone. At the head of the accessor's machine code, an access stays two
instructions long, and the interpreter's primitive can make the same short
test.

Whatever is chosen here, the code zone is worth a look by itself: 16 MB in
place of the default halves the kernel's part of the boot on the VM as it
is, and makes the translation before it a second or two slower
([experiment](../../experiments/jit-inline-memory-access.md#the-kernels-boot)).

## When to turn back

- If registering cannot be made safe in a contained change (the object
  moves or dies while registered, or saving and loading an image leaves a
  stale address): publish option 2 with a larger code zone, or stay with
  option 1. Nothing else depends on the choice, since no method changes.
- If a load in option 3 is still above half of today's: read the machine
  code again before going on to option 4, as was done here.
- If the larger code of either option keeps the kernel's boot slower than
  today's: compile the access in place only in methods that have run often
  enough to matter, or stay with option 1.

## Open

- How the memory is registered: a new numbered primitive, or a slot of the
  special objects array that the VM reads. The second needs no primitive
  and costs the access one more load.
- Whether the 64-bit accessors keep their own path. In place, a value
  that is not a SmallInteger takes the send, in both directions.
- The 37 ns that an access costs on arm64 once the selector has been sent
  to many classes from one place
  ([experiment](../../experiments/jit-inline-memory-access.md#a-selector-that-many-classes-answer)).
  It was not explained, and it is in the VM as released.
