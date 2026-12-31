# Design

How Linux is meant to run on the Pharo VM as an architecture. This is a
design for a system that mostly does not exist yet; the
[README](../../README.md#status) says what does.

## How to read these pages

Each page separates two kinds of statement.

- **Verified** statements were checked on 2026-12-31 against a primary
  source, which is linked, or by trying the thing on the development machine
  (Linux aarch64), in which case the command and the result are in
  [measurements](../measurements.md). The versions that were read are listed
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
| [llvm-backend-route.md](llvm-backend-route.md) | What would a real `--target=pharo` take? (Not started; decided after the kernel runs) |
| [wasm-route.md](wasm-route.md) | How is WebAssembly used as the reference and as the fallback, and what would translating wasm look like? |
| [vm-changes.md](vm-changes.md) | What is added to the VM, where, and how is the fork kept close to upstream? |
| [kernel-port.md](kernel-port.md) | What does `arch/pharo` contain, and what does it ask Pharo to do? |
| [images.md](images.md) | Which Pharo image translates, which one runs the kernel, and what passes between them? |
| [prior-art.md](prior-art.md) | Who has put a hosted kernel into `arch/`, or run C on another VM, and what do we take from them? |
| [plan.md](plan.md) | In which order is this built, how is each stage checked, and what has to be measured? |

A page on performance (where the time goes in translated code, and what the
ceiling is with and without VM changes) is planned; the measurements for it
are being taken. Until it exists, the numbers are in
[measurements](../measurements.md) and the expectations in
[vm-changes.md](vm-changes.md#candidates).

The reasons for the choices the design builds on are in
[decisions](../decisions/README.md).
