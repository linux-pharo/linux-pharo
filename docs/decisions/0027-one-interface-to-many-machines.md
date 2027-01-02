# 0027 One interface to many machines, and what it asks of the guest

- Date: 2027-01-02
- Status: Proposed; built. The script that runs a command, and the line that
  asks it to stop, have given way to an agent
  ([0030](0030-an-agent-runs-the-programs-of-a-guest.md))
- Decided by: not decided; proposed while building the stage with many small
  machines ([plan](../design/plan.md#many-small-machines-driven-by-docker))

## Context

Several machines already run in one image. The `docker` command, and later a
Vagrant provider, should be thin layers on one place in Pharo that starts,
stops and lists machines. Three things had to be chosen: how a guest is told
what to run and how its exit status comes back; how it is asked to stop; and
how the machines share the processor with each other and with the image.

## Decision

**One object per guest, kept by name in a hypervisor.** A guest is created,
started, waited for, stopped and removed; its console keeps every byte and
answers from any position; changes are announced. The names follow what a
container needs ([hypervisor.md](../design/hypervisor.md)).

**The command goes in the initramfs.** A second cpio archive behind the
user's holds a script that becomes the first program. The kernel already
unpacks archives one after the other, so neither the kernel nor the user's
file system changes. The exit status comes back in the panic that the kernel
raises when its first program ends.

Not taken: the command on the kernel's command line (quoting is limited and
the exit status has no way back); a new function of `arch/pharo` that hands
over a command and takes a status (a change of the kernel for what user space
can do).

**Asking to stop is a line on the console**, which the script reads. It costs
nothing in the kernel. Its weaknesses: a guest without a command hears it
only when its shell reads, and it shows in the console. Not taken yet: an
interrupt that the kernel turns into the signal of a power button, which
would work for any guest.

**The guests run below the user interface**, and take turns because a
process just above them wakes every 10 ms. Not taken: guests above the user
interface, as one machine runs today, with something that suspends them in
turn: a guest that loops would stop whoever wants to stop it.

## Consequences

- A guest needs `/bin/sh` in its initramfs to run a command.
- Anything in the image at or below the guests' priority waits while a guest
  computes.
- A Docker or Vagrant layer talks to `LPHypervisor` and `LPGuest` and to no
  machine class.
