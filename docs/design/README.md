# Design

How Linux runs on the Pharo VM as an architecture, and how it is meant to go
on. The kernel boots to a shell; the [README](../../README.md#status) says
what works and what does not.

## How to read these pages

Each page separates two kinds of statement.

- **Verified** statements were checked against a primary source, which is
  linked, or by trying the thing, in which case the command and the result
  are in [measurements](../measurements.md). Where no other day is named, that
  was on 2026-12-31. The versions that were read are listed
  [there](../measurements.md#what-was-read-and-what-was-not) too.
- **Not verified** statements are design reasoning: what we expect to work
  and how we intend to build it. Sections and tables that consist of such
  reasoning say so at the top. Treat them as plans that measurements may
  overturn.

Statements checked "in the image" were checked in a Pharo 14 image, and
links into Pharo's sources point at its `Pharo14` branch. The project has
since moved its base to Pharo 15
([decision 0012](../decisions/0012-build-on-pharo-15.md)); the statements
are expected to hold there but have not been re-checked one by one.

Where something was looked for and not found, the page says how it was
looked for. That is not a claim that it does not exist.

## Pages

| Page | Question it answers |
|---|---|
| [overview.md](overview.md) | What are the parts, and how does a C function end up running in an image? |
| [machine.md](machine.md) | What kind of machine is the Pharo VM, seen from a C program? |
| [translation.md](translation.md) | How does LLVM IR become Pharo methods, and what happens at the limits? |
| [llvm-backend-route.md](llvm-backend-route.md) | What would a real `--target=pharo` take? (Not started, and not decided) |
| [wasm-route.md](wasm-route.md) | How is WebAssembly used as the reference, and what would translating wasm look like? |
| [vm-changes.md](vm-changes.md) | What is added to the VM, where, and how is the fork kept close to upstream? |
| [performance.md](performance.md) | Where does the time go in translated code, what is the ceiling with and without VM changes, and in which order is it made faster? |
| [kernel-port.md](kernel-port.md) | What does `arch/pharo` contain, and what does it ask Pharo to do? |
| [kernel-features.md](kernel-features.md) | Which features of Linux run when they are turned on, what do they cost, and what is still in the way? |
| [user-space.md](user-space.md) | What do a user program and the kernel agree on: system calls, memory, starting a program, signals? |
| [network.md](network.md) | How do machines in one image reach each other, what does the switch between them do, and what does a frame cost? |
| [computer.md](computer.md) | Which parts of a computer are there when this Linux starts, and which are missing? |
| [hypervisor.md](hypervisor.md) | How are many machines started, stopped and listed in one image, and what answers the `docker` command? |
| [kvm.md](kvm.md) | How does a program of this Linux run a guest on the real CPU, and what keeps the guest in its memory? |
| [guest-systems.md](guest-systems.md) | Which other operating systems are run on this Linux as demonstrations, on which emulators, and why not rebuilt? |
| [images.md](images.md) | Which Pharo image translates, which one runs the kernel, and what passes between them? |
| [prior-art.md](prior-art.md) | Who has put a hosted kernel into `arch/`, or run C on another VM, and what do we take from them? |
| [plan.md](plan.md) | In which order is this built, how is each stage checked, and what has to be measured? |

How to look into a kernel that runs is in
[skills/debugging](../../skills/debugging/SKILL.md).

The reasons for the choices the design builds on are in
[decisions](../decisions/README.md).
