# Inlining `+` of two variables in the JIT: tried, not adopted

The JIT turns `a + b` into machine code on the spot only when one operand is
a SmallInteger constant (or `self` in a SmallInteger method). Otherwise it
emits a send, and says why in `StackToRegisterMappingCogit>>genSpecialSelectorArithmetic`:
"the inline cache and primitive code is not terribly slow so wasting time on
duplicating tag tests is pointless". The code for two operands of unknown
type is already there (two tag tests, the addition, an overflow test, and the
send as the slow path); one condition keeps it from being used.

`jit-inline-add.patch` lifts that condition for `+` only. It applies to
pharo-vm at `884efbed9` (the `linux-pharo` branch on 2027-01-01).

## What was measured

Two VMs built from the same sources, without and with the patch. Answers are
the same in both, including overflow into LargePositiveInteger, floats,
fractions and string concatenation.

Neoverse-V1 (a cloud machine, idle), Pharo 14 image, minimum of five runs,
the two VMs alternated, two rounds (both shown). Loops of ten million
iterations in a compiled method, in milliseconds:

| Loop body | Without | With |
|---|---|---|
| `s := s + i` | 30, 29 | 27, 26 |
| `s := s + i bitAnd: 16rFFFFFFFF` | 29, 28 | 32, 32 |
| three additions of variables and two masks | 60, 64 | 60, 59 |
| `s := s + 3` (already inlined) | 19, 23 | 23, 23 |
| `x := x + y` with floats (the tag test fails, then the send) | 80, 80 | 84, 82 |
| `s := s - i` (not touched) | 29, 31 | 28, 28 |

Ordinary code, minimum of three runs, in milliseconds:

| Workload | Without | With |
|---|---|---|
| `x := x + y` with floats in a block, 10M | 76, 78 | 82, 82 |
| large integer plus large integer, 2M | 378, 384 | 418, 383 |
| large integer plus small integer, 2M | 399, 409 | 411, 401 |
| `3000 factorial`, 20 times | 62, 61 | 61, 61 |
| fraction plus fraction, 1M | 187, 194 | 190, 193 |
| point plus point, 5M | 96, 95 | 95, 96 |
| sort one million random integers | 2089, 2064 | 2091, 2115 |
| dictionary, 500k `at:put:` and `at:` | 1078, 1136 | 995, 1069 |
| print 200k integers to a stream | 53, 53 | 52, 53 |
| compile 300 methods | 44, 44 | 43, 46 |
| `inject:into:` over ten million integers | 164, 166 | 162, 162 |
| starting the image and evaluating `3 + 4` | 228, 228 | 228, 240 |

Code compactions during the ordinary workloads: 6 in every run. Time spent
in the JIT: 26 to 27 ms in every run.

The translated test loop (`mix_loop` of llvm2pharo, measured separately on a
Neoverse-V2) did not change: 5,336 and 5,295 ns without, 5,409 and 5,472 ns
with. In the hand-written form that keeps values on the expression stack it
went from 4,361 and 4,184 ns to 4,068 and 4,053 ns.

On the slower Neoverse-N1 development machine a send costs more, and
`s := s + i` went from about 88 to about 57 ms; that machine was too busy
for those numbers to count for more than a direction.

## Reading

- On a current core the send is nearly as cheap as the inlined code, so the
  gain is at most a tenth on a loop that does nothing else, and float
  additions pay a few percent for the tag test that fails.
- `mix_loop` has seven sends per iteration; the patch removes two. As long
  as one send is left in a chain of operations, the value still goes through
  memory around it, and that wait is what costs.
- `*`, `bitShift:` and `bitXor:` would have to be inlined too, and `bitXor:`
  is an ordinary send that the special-selector mechanism does not see.

So this is not proposed upstream, and it is not on the `linux-pharo` branch.
Arithmetic in translated code is left to the VM's own instructions for it
(docs/design/vm-changes.md), which the translator emits directly.
