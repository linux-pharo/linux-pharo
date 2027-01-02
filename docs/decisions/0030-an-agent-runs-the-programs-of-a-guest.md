# 0030 An agent runs the programs of a guest

- Date: 2027-01-02
- Status: Proposed; built
- Decided by: not decided; proposed while building `docker run -it` and
  `docker exec`. Takes the place of the script of
  [0027](0027-one-interface-to-many-machines.md)

## Context

A guest has one console, and with a command a shell script was its first
program: it ran that one command, with nothing to read. `docker run -it` asks
for a terminal that is typed on, `docker exec` for more programs in a machine
that runs, and both for a standard error apart from the output.

## Decision

**A small C program is the first program of a guest with a command**
(`tools/machines/agent.c`). It starts programs when the image asks for it,
each on a pseudo terminal or on pipes of its own, and carries what they read
and write over the one console, in frames. `run -it`, `exec`, standard error,
standard input and the size of a terminal are then one mechanism. It is how
the hypervisors that run containers in machines do it.

**The command is process 1 of a PID namespace**, and what `exec` starts joins
that namespace. The kernel then does what the script imitated or could not
do: process 1 gets only the signals that it handles, every program ends with
it, and `ps` shows what a container shows.

Not taken: a console for each program (`hvc1`, `hvc2`, ...). The number is
fixed when the machine starts, the driver of `arch/pharo` and the host
interface would change, a console that is not a terminal has no way to say
that the input has ended, and something in the guest would have to start the
programs all the same. Not taken: a new line for the script to read. A shell
cannot read from several programs at once and tell their output apart.

## Consequences

- The kernel of the machines needs pseudo terminals and PID namespaces
  (`tools/machines/kernel.config`), so `build.sh`'s does not do.
- A guest no longer needs a shell in its initramfs to run a command.
- Whoever makes a hypervisor gives it the agent (`agent:`). Guests without a
  command need none, and cannot `exec`.
- The console of such a guest is not for a person to read while it runs; the
  kernel's messages are still told apart, because they are ASCII and a frame
  begins with a byte that is not.
