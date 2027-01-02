# Virtual machines on the real CPU

A program of the Linux in the image opens `/dev/kvm`, makes a virtual
machine, and the guest's code runs on the real processor: the KVM of the
computer that Pharo runs on does the work. The interface is KVM's own, so the
program is an ordinary one. `tools/kvm/boot.c` starts an x86_64 Linux with it
and is the same source inside and outside.

As on a real computer, it is there when the processor can do it. `./build.sh`
and `tools/boot/boot.sh` pass the host's device on when you may open it, and
otherwise the file is missing and nothing is said about it. `KVM=0` leaves it
out, `KVM=1` insists.

```sh
./build.sh fetch && ./build.sh build
tools/kvm/run.sh        # needs a /dev/kvm that you may open, on x86_64
```

From Smalltalk, a machine has it when it is given one before it starts:

```smalltalk
machine kvm: LPKvm new
```

A kernel without `CONFIG_PHARO_KVM` has no driver. Every kernel that
`tools/boot/build.sh` configures has it.

What ran, and where: [measurements](../measurements.md#guests-on-the-real-cpu).
Only x86_64 was tried. GitHub's arm64 machines have no `/dev/kvm`.

## The parts

| Part | What it does |
|---|---|
| `arch/pharo/kernel/kvm.c` | File descriptors, one request at a time for a processor, and a task that sleeps while its guest runs. It passes requests on unread |
| `LPKvm` | What the machine asks. Holds the host's files by numbers; the kernel never sees a descriptor of the host |
| `LPKvmSystem`, `LPKvmGuest`, `LPKvmProcessor` | `/dev/kvm`, a machine, a processor: which requests exist, and how an argument is checked and translated |
| `LPHostThread` | A thread of the host that makes system calls while the image goes on |
| `LPKvmMemoryKeeper`, `LPPinnedMemory` | Keep a program's memory where the host can use it |

`checks/kvm` runs guests from Pharo without any Linux.

## Memory

A guest's memory is memory of the program. The program's memory is a
`ByteArray` ([0025](../decisions/0025-a-memory-of-its-own-for-every-process.md)),
so its bytes already lie in the host process, and KVM can be told their
address. Nothing is copied. Two things have to be true first, and they become
true when a program opens `/dev/kvm`:

- **The ByteArray does not move.** It is pinned. When the program maps more
  memory than it holds, a larger one takes its place, as for every program;
  then the host is given the new addresses of all ranges. That needs all
  processors of the guest to stand still, so a program with several threads
  gets `ENOMEM` for a mapping that would need it while a guest runs.
- **It begins at the beginning of a page.** KVM takes only whole pages of the
  host. The VM pins an object where it happens to allocate it, and an
  object's bytes begin 16 bytes after the object. There is no way to ask for
  an address, so `LPPinnedMemory` allocates one, computes how long the next
  has to be for the one after it to begin right, and repeats until one does.
  A primitive of the VM would do it in one step.

## Running without stopping the image

`KVM_RUN` returns when the guest stops, and a guest may never stop. Each
processor therefore has a thread of the host for itself, a worker of Pharo's
threaded FFI. The task in the kernel starts the run, sleeps on a wait queue
and is woken by an interrupt (`PHARO_IRQ_KVM`) when the guest has stopped.
Other tasks, other machines and the rest of the image go on.

A signal for the sleeping task has to stop the guest. All signals are blocked
in the worker's thread, and `KVM_SET_SIGNAL_MASK` lets one through while the
guest runs. Sent to that thread, it ends the run with `EINTR`, whether it
arrives during the run or just before it. The signal never runs a handler; it
is taken back afterwards with `rt_sigtimedwait`.

The worker calls a few instructions of machine code instead of the C
library's functions, because `errno` does not survive: after every call the
VM wakes the image with a write to a pipe and an `fsync` of that pipe, which
fails with `EINVAL` in the same thread.

## struct kvm_run

On a real host the program and KVM share the pages of `struct kvm_run`. A
`ByteArray` cannot share pages with a file, so `mmap` of a processor gives the
program a copy: the image copies it to the host's pages before each run and
back after it. The layout is the same on both sides, because the 64-bit
integers of this machine are aligned to 8 bytes as on x86_64. What a program
writes there *during* a run, from another thread or a signal handler
(`immediate_exit`), is not seen until the next one. The signal itself stops
the guest.

Writes that KVM would collect in a ring behind `struct kvm_run`
(`KVM_REGISTER_COALESCED_MMIO`) stop the guest one by one here. The ring is
one page for all processors of a guest, which copies cannot be. The request
succeeds and the ring stays empty.

## KVM_IOEVENTFD

An eventfd that goes up when the guest writes to an address belongs to the
Linux in the image, and the host cannot know it. So `arch/pharo/kernel/kvm.c`
answers this request itself. When the guest has stopped at a write, it looks
for an eventfd that waits for it, signals that, and starts the guest again;
the program sleeps on. It costs an exit, as every write does, but no way
through the program.

## Room for threads

A program that has opened `/dev/kvm` gets 32 MiB more memory than it asks
for, whenever its memory is made anew. While a guest runs the memory cannot
move, and a program such as kvmtool starts threads then.

## kvmtool

[`tools/kvmtool`](../../tools/kvmtool) builds
[kvmtool](https://github.com/kvmtool/kvmtool), with one mistake of its network
repaired, for the Linux in the image and starts an ordinary Linux with it: Alpine for x86_64, with its own
kernel and a disk of its own, in which Docker's own programs run containers.
Three headers stand in place of kvmtool's, because they are written for an
x86: `cpuid` is a question to `/dev/kvm`, `mfence` is a request that a thread
of the host answers, and the BIOS is an array.

What kvmtool asked of KVM outside, from its start to the end of the
containers: 24 different requests, `KVM_RUN` 5,726 times. Missing here were
the answers for three capabilities (`COALESCED_MMIO`, `IRQ_ROUTING`,
`IOEVENTFD`) and four requests (`KVM_SET_GSI_ROUTING`, `KVM_IOEVENTFD`, and
the two of coalesced writes).

## What a program must not be able to do

- **Name memory that is not its own.** `LPKvmGuest` checks every range against
  the program's memory before the host hears of it. An address of a program
  is an offset, so one that passes the check cannot mean anything else.
- **Change a structure after it was checked.** The guest's processor may be
  writing to the program's memory at the same moment. Every structure is
  copied first, and the size of one that ends in a list is the size that was
  checked, whatever its count says by then.
- **Use a request that names something of the host**: file descriptors
  (`KVM_IRQFD`, `KVM_CREATE_DEVICE`) and pointers inside of
  structures (`KVM_GET_DIRTY_LOG`, `KVM_GET_ONE_REG`). The classes list the
  requests that are passed on; any other is `ENOTTY`, and
  `KVM_CHECK_EXTENSION` answers 0 for capabilities that would need one.
- **Use another process's machine.** The child of a `fork` has the
  descriptors but another memory, and gets `EIO`, as from KVM.
- **Keep memory after its end.** When a process ends, its ranges are taken
  from the guest before the `ByteArray` can serve another process.

The guest itself is kept in its machine by the processor and the host's
kernel. Whoever passes `/dev/kvm` on trusts that, and gives every program of
that Linux that may open the device a way to use the real CPU for as long as
it likes.

## Not there

- The minimal image cannot do it: it has no FFI.
- No log of written pages, no `irqfd`, no devices inside of KVM
  but the interrupt controllers and the timer. QEMU would ask for more.
- Memory mapped with `MAP_SHARED | MAP_ANONYMOUS`, which many examples use for
  a guest, is refused here as everywhere in this system. `MAP_PRIVATE` works.
