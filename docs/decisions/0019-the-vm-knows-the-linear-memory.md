# 0019 Memory access: the memory is the receiver's

- Date: 2027-01-01, rewritten the same day
- Status: Working plan. Nothing has to be built for it: it is how the
  released translator and VM work
- Decided by: two independent reviews had agreed on the opposite, a memory
  registered with the VM, as the next thing to build and measure (the
  maintainer delegates choices of this kind to them). It was built and
  measured. Then the design moved to several machines in one image and a
  memory for every process, which one registration cannot serve
- The name of this file is from the first version

## What was decided

A load or a store finds the memory in its receiver. The machine or the
program whose method runs holds its memory, a `ByteArray`, in an instance
variable; the translated method pushes that variable and sends the accessor
(`uint32AtOffset:` and the others) to it, and the size is read from the
object. **The VM is not told which object is a linear memory**, and no
state of the VM names one.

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
how the machine code knows what it is given: by finding out at every
access, or by being told once which object the memory is.

Two things were decided after the first version of this record, and both
count against "the memory" in the singular. Several machines run in one
image and talk to each other ([network.md](../design/network.md)), and
every process has a memory of its own
([0025](0025-a-memory-of-its-own-for-every-process.md)).

## Options

### 1. The accessor sends as they are

A send and a primitive, which the JIT compiles into the accessor's machine
code. Nothing to maintain.

- **Good for:** every memory is the same: the kernel's, that of each
  process, a second machine's. An address outside fails in the image, as an
  error that says where, and becomes the program's `SIGSEGV`
  ([0025](0025-a-memory-of-its-own-for-every-process.md)).
- **Cost:** 3.8 and 5.5 ns per load and store on the arm64 machine, in code
  where they are every fourth instruction.

### 2. The accessor sends compiled in place, for any ByteArray

Built and measured
([experiment](../../experiments/jit-inline-memory-access.md)).

- **Gain:** a fifth to a quarter per access. It too takes the memory from
  the receiver, so it serves every memory.
- **Cost:** 34 to 42 instructions of machine code per access, and the
  kernel's part of the boot at the default code zone takes about twice as
  long (below).

### 3. The same, with one memory registered with the VM

The image tells the VM once which object is the linear memory: a pinned
`ByteArray`, kept in VM variables with its size. The machine code tests
only that the receiver is that object and that the offset is below the
registered size. Two places for the test were built: in place of every
send, and at the head of the accessor's own machine code.

- **Gain:** the largest of all in place of the send, for the one memory
  that is registered.
- **Cost:** every other memory pays for a test that fails. A registered
  object has to be kept alive, in place and writable, and the variables have
  to follow when an image is saved and loaded; none of that was built.

### 4. New instructions against the registered memory

The plan in [vm-changes.md](../design/vm-changes.md#proposed-instruction-set).
Not built. It needs the registration of option 3, a second encoding in the
translator, and methods that a released VM cannot run.

## What was measured

Nanoseconds for one 32-bit access, and milliseconds for the kernel's part
of the boot. Option 2 is the JIT that compiles the access for any
`ByteArray`, 3a is registered with the test in place of the send, 3b
registered with the test at the head of the accessor. Two rented machines,
in a later series than the experiment's. An access by option 1 is not the
figure of the first series (1.8 in place of 3.8 ns for the arm64 load), and
why was not looked for: compare within this table only.

| | arm64: 1 | 2 | 3a | 3b | x86_64: 1 | 2 | 3a | 3b |
|---|---|---|---|---|---|---|---|---|
| Load, the registered memory | 1.8 | 1.1 | 0.1 | 0.6 | 3.4 | 1.4 | 1.8 | 2.2 |
| Load, each offset read from memory | 4.2 | 3.3 | 3.3 | 3.9 | 2.6 | 1.3 | 0.7 | 1.1 |
| Load, a memory that is not registered | 1.7 | 1.1 | 2.1 | 2.1 | 3.3 | 2.6 | 3.0 | 3.3 |
| Store, the registered memory | 4.3 | 3.6 | 3.0 | 3.9 | 1.7 | -0.3 | 0.6 | 0.8 |
| `struct_ptr`, twenty accesses | 166 | 149 | 129 | 145 | 156 | 135 | 106 | 129 |
| Boot, the default code zone | 75 | 174 | 108 | 70 | 73 | 132 | 111 | 71 |
| Boot, a code zone of 16 MB | 40 | 49 | 44 | 41 | 45 | 50 | 47 | 44 |
| 17,000 calls of `checks/kernel-lib` | 221 | 214 | 213 | 215 | 302 | 307 | 300 | 298 |

(Times are less the same loop without the access, which is how one of them
comes out below zero: read differences of a few tenths of a nanosecond as
none.)

The line set before measuring was: a load in at most half the time on both
machines, and a boot that is not slower at the default code zone. 3a is
just short of it for the load on x86_64 and misses the boot on both; 3b has
the boot and misses the load on x86_64. In the calls of `checks/kernel-lib`, which are the kernel's own
functions, none of them shows by more than 4%.

## Decision

**Option 1, and no registration.**

- One registered memory is the wrong shape by now. With a memory for every
  process, the code of user programs would always take the path of "not
  registered", which in the loop is slower than today on arm64. Registering
  at every switch would make the switch the place that must never be
  forgotten, in the VM, for the sake of speed.
- Neither form of it met the line that was set for adopting it.
- It costs what the image gives for nothing: an address is checked against
  the object it is used on, and the check is right whatever is switched,
  copied, grown or saved. That check is also the whole protection between
  processes.

If memory access is made faster, it is by a cheaper way to take the memory
and its size from the receiver: option 2 is the form that exists, with the
16 MB code zone that the run scripts pass now, and with the test done once
for several accesses of a method in place of once for each.

## When to take it up again

- Where a profile of real work shows the checks as a large part. The places
  to look are in [performance.md](../design/performance.md).
- If the size of the code is what stops option 2: compile the access in
  place only in methods that have run often.

## Open

- Whether the memories are pinned. They are not today: the garbage
  collector may move them, which costs a copy and is otherwise harmless, as
  nothing outside of the image holds an address of one.
