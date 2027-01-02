# 0020 A function stops at the instruction that cannot be translated; floating point waits

- Date: 2027-01-01
- Status: Accepted

## Context

The translator implements what the kernel needs and refuses the rest by
name ([0004](0004-scope-is-what-linux-needs.md)). When it is told to go on
anyway, as every script that translates a whole program does, a function
that held one instruction it could not translate was replaced by a method
that fails when the function is called.

That was right for the kernel, where such a function is a gap to close, and
the kernel has none. It was wrong for the first program with a C library.
musl's `printf_core` holds one load of a `long double`, on the path of the
conversions for floating point. The whole function became a stub, and a
`printf` with nothing but `%d` and `%s` printed nothing.

Counted in that program (`hello`, linked with musl: 50 functions, 4,067
instructions): 47 instructions cannot be translated, 46 of them floating
point and one an array of variable size where numbers with a fraction are
formatted. They are in 7 functions: `printf_core`, `pop_arg`, `fmt_fp`,
`frexpl`, `scalbn`, `__fpclassifyl` and `__signbitl`. A program that prints
integers and strings gets to none of them.

## Decision

**An instruction that cannot be translated becomes a stop in its place.**
The method is built as usual, and where the instruction would be it sends a
message that raises an error naming the function and the instruction. The
function works on every path that does not get there. A function that
cannot be translated as a whole (more values alive at once than a method
holds, a method the bytecode builder refuses) is replaced as before.

**The three kinds are counted apart**, wherever functions are counted:
translated, translated in part (each named, with the instructions that are
missing), not translated. The line `tools/boot/boot.sh` prints for the
kernel has both of the last two, so that a kernel that is no longer whole
cannot hide behind "0 could not be".

**Floating point is not added now.** It is added when a program that
computes with it is wanted (`awk`, `sort -g`), `double` first, then
`float`.

*Since then it has been added, for `double` and `float`, when `awk` and an
mruby with floating point were wanted ([translation.md](../design/translation.md#floating-point)).
`long double` is still not computed with: user programs and their C library
are compiled with `-Xclang -mlong-double-64`, which makes it a `double`.*

Asking the translator for an error instead of going on is unchanged: one
error lists everything it met.

## Why

- With the change, and musl as it is, `hello` prints `printf works, 2
  arguments, 40 + 2 = 42`. Of its 50 functions 43 are translated, 7 in
  part, none is a stub.
- The stop is as loud as the stub was. A program that does get to floating
  point ends there with the name of the function and of the instruction,
  which is the next thing to implement.
- It holds for the next library function with one such path, not only for
  `printf`.

## Options not taken

- **Add `double` now.** It would not have helped: what `printf_core` loads
  is a `long double`, 128 bits wide with this triple, and `fmt_fp` computes
  with it. Printing a number with `%f` needs arithmetic on that type, which
  is a larger piece of work than `double`, and nothing that is to run next,
  up to a shell, asks for it. It would also have left the general problem:
  one instruction on a path nobody takes costs the whole function.
- **Replace musl's `printf`** with one that has no floating point. The
  library would no longer be the one everybody else runs, the patch would
  have to be carried along with every new version, and the next function
  with such a path would need its own.

## What this costs

- A missing instruction is now found when a program runs into it, not when
  the program is loaded. The lists at translation time say in advance which
  functions can stop.
- A function may have done part of its work when it stops. The error ends
  the program, as the stub did, so nothing goes on with half a result.
- The emitters of the translator have to decide whether they can translate
  an instruction before they emit anything. The translator checks this for
  every instruction, and falls back to the stub for a function where it
  does not hold.

## Since then

2027-01-01: values of `float` and `double` are carried, as the integers their
bits make: loaded, stored, passed, returned, in constants and in the initial
memory. TinyCC needed that and no more
([tools/tinycc](../../tools/tinycc)): it reads the numbers of a source and
writes their bits. Arithmetic, comparisons and conversions stop as above, and
so does everything about `long double`.

## When to turn back

- If programs that are wanted keep ending in such stops, the missing
  instructions are implemented in the order of how often they are met; that
  is the plan of [0004](0004-scope-is-what-linux-needs.md) and this record
  does not replace it.
- If a stop is ever found to let a program go on with a wrong value instead
  of ending it, the stub for the whole function comes back until that is
  understood.
