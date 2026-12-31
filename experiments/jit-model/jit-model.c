/*
 * jit-model.c: what would the JIT's machine code cost, before anyone writes the JIT?
 *
 * Each function below is one shape of machine code for the same C loop (mix_loop of
 * llvm2pharo's tests/c/basics.c), for a read from linear memory, or for a 64-bit
 * multiplication, written in C so that clang produces roughly what a simple JIT would:
 *
 *   - a method temporary is a slot of a volatile array (the JIT keeps temporaries in the
 *     frame, in memory, and reloads them);
 *   - R(x) puts a value into a register and hides it from the optimizer, as a value on the
 *     expression stack between two bytecodes is in a register and nothing is folded
 *     across bytecodes;
 *   - integers are tagged as SmallIntegers are (value << 3 | 1);
 *   - a backward jump tests the stack limit, as the VM does to notice events.
 *
 * These are estimates of code that does not exist, not measurements of a VM. The one
 * model of code that does exist ("today") agreed with the real VM within about 10%,
 * although it assumes four sends per round where the real machine code has seven.
 *
 *   clang -O2 -fno-strict-overflow -o jit-model jit-model.c && ./jit-model
 *
 * Prints nanoseconds per call, the minimum of five runs. The exit status is non-zero if
 * a slow path was taken, which would mean a model is wrong.
 * The numbers and what follows from them: docs/design/performance.md.
 */
#include <stdint.h>
#include <stdio.h>
#include <time.h>
typedef uint64_t oop;
#define TAG(x) ((((oop)(x)) << 3) | 1)
#define UNTAG(x) ((int64_t)(x) >> 3)
#define M32 0xFFFFFFFFull
#define NI __attribute__((noinline))
#define R(x) ({ oop _r = (x); __asm__ volatile("" : "+r"(_r)); _r; })
volatile oop stackLimit = 0;
volatile int slowHits;
NI void slow(void) { slowHits++; }
#define EVENT_CHECK() do { if (__builtin_expect((oop)__builtin_frame_address(0) < stackLimit, 0)) slow(); } while (0)

/* Native: what clang -O2 makes of the C. */
NI unsigned mix_native(unsigned seed, unsigned n) {
	unsigned s = seed, i; n &= 0xff;
	for (i = 0; i < n; i++) { s = s * 31u + i; s ^= s >> 7; s += (s << 3) | (i & 5u); }
	return s;
}

/* Today: + bitAnd: bitOr: and comparisons inlined with tag and overflow checks; * bitShift: bitXor: are sends. */
typedef oop (*binop)(oop, oop);
NI oop primMul(oop a, oop b) { if (!(a & b & 1)) slow(); int64_t r; if (__builtin_mul_overflow(UNTAG(a), (int64_t)(b - 1), &r)) slow(); return (oop)r + 1; }
NI oop primShift(oop a, oop b) { if (!(a & b & 1)) slow(); int64_t n = UNTAG(b), v = UNTAG(a); if (n >= 0) { int64_t r = v << n; if ((r >> n) != v || ((r << 3) >> 3) != r) slow(); return TAG(r); } return TAG(v >> -n); }
NI oop primXor(oop a, oop b) { if (!(a & b & 1)) slow(); return (a ^ b) | 1; }
volatile binop sendMul = primMul, sendShift = primShift, sendXor = primXor;
volatile oop cacheTag = 1;
#define SEND(f, a, b) ({ oop _a = (a), _b = (b); if ((_a & 7) != cacheTag) slow(); (f)(_a, _b); })
static inline oop chkAdd(oop a, oop b) { if (!(a & b & 1)) slow(); oop r; if (__builtin_add_overflow((int64_t)a, (int64_t)(b - 1), (int64_t *)&r)) slow(); return r; }
static inline oop chkAnd(oop a, oop b) { if (!(a & b & 1)) slow(); return a & b; }
static inline oop chkOr(oop a, oop b) { if (!(a & b & 1)) slow(); return a | b; }
static inline int chkLt(oop a, oop b) { if (!(a & b & 1)) slow(); return (int64_t)a < (int64_t)b; }
NI oop mix_today(oop seed, oop n0) {
	volatile oop f[16];
	f[0] = seed; f[1] = n0;
	f[2] = chkAnd(f[1], TAG(255)); f[3] = f[0]; f[4] = TAG(0);
	while (chkLt(f[4], f[2])) {
		f[5] = chkAnd(R(SEND(sendMul, f[3], TAG(31))), TAG(M32));
		f[6] = chkAnd(R(chkAdd(f[5], f[4])), TAG(M32));
		f[7] = SEND(sendShift, f[6], TAG(-7));
		f[8] = SEND(sendXor, f[7], f[6]);
		f[9] = SEND(sendShift, R(chkAnd(f[8], TAG(0x1FFFFFFF))), TAG(3));
		f[10] = chkAnd(f[4], TAG(5));
		f[11] = chkOr(f[9], f[10]);
		f[3] = chkAnd(R(chkAdd(f[8], f[11])), TAG(M32));
		f[4] = chkAnd(R(chkAdd(f[4], TAG(1))), TAG(M32));
		EVENT_CHECK();
	}
	return f[3];
}


/* Checked, inlined: the same bytecode as today, but every arithmetic send compiled inline with its tag and overflow checks
 * (a JIT change only, no new instructions). slots = one frame slot per value; trees = expression trees. */
static inline oop chkMul(oop a, oop b) { if (!(a & b & 1)) slow(); int64_t r; if (__builtin_mul_overflow(UNTAG(a), (int64_t)(b - 1), &r)) slow(); return (oop)r + 1; }
static inline oop chkShr(oop a, int n) { if (!(a & 1)) slow(); return TAG(UNTAG(a) >> n); }
static inline oop chkShl(oop a, int n) { if (!(a & 1)) slow(); int64_t v = UNTAG(a), r = v << (n + 3); if ((r >> (n + 3)) != v) slow(); return (oop)r | 1; }
static inline oop chkXor(oop a, oop b) { if (!(a & b & 1)) slow(); return (a ^ b) | 1; }
NI oop mix_checked_inline_slots(oop seed, oop n0) {
	volatile oop f[16];
	f[0] = seed; f[1] = n0;
	f[2] = chkAnd(f[1], TAG(255)); f[3] = f[0]; f[4] = TAG(0);
	while (chkLt(f[4], f[2])) {
		f[5] = chkAnd(R(chkMul(f[3], TAG(31))), TAG(M32));
		f[6] = chkAnd(R(chkAdd(f[5], f[4])), TAG(M32));
		f[7] = chkShr(f[6], 7);
		f[8] = chkXor(f[7], f[6]);
		f[9] = chkShl(R(chkAnd(f[8], TAG(0x1FFFFFFF))), 3);
		f[10] = chkAnd(f[4], TAG(5));
		f[11] = chkOr(f[9], f[10]);
		f[3] = chkAnd(R(chkAdd(f[8], f[11])), TAG(M32));
		f[4] = chkAnd(R(chkAdd(f[4], TAG(1))), TAG(M32));
		EVENT_CHECK();
	}
	return f[3];
}
NI oop mix_checked_inline_trees(oop seed, oop n0) {
	volatile oop f[8];
	f[0] = seed; f[1] = n0;
	f[2] = chkAnd(f[1], TAG(255)); f[3] = f[0]; f[4] = TAG(0);
	while (chkLt(f[4], f[2])) {
		oop a = R(chkMul(f[3], TAG(31)));
		a = R(chkAnd(R(chkAdd(a, f[4])), TAG(M32)));
		oop b = R(chkShr(a, 7));
		a = R(chkXor(a, b));
		b = R(chkShl(a, 3));
		oop c = R(chkAnd(f[4], TAG(5)));
		b = R(chkOr(b, c));
		f[3] = R(chkAdd(a, b));
		f[4] = chkAdd(f[4], TAG(1));
		EVENT_CHECK();
	}
	return chkAnd(f[3], TAG(M32));
}

/* Unchecked instructions, slots: 32-bit instructions without checks, one frame slot per value. */
NI oop mix_unchecked_slots(oop seed, oop n0) {
	volatile oop f[16];
	f[0] = seed; f[1] = n0;
	f[2] = TAG(UNTAG(f[1]) & 255); f[3] = f[0]; f[4] = TAG(0);
	while ((int64_t)f[4] < (int64_t)f[2]) {
		f[5] = TAG((UNTAG(f[3]) * 31) & M32);
		f[6] = TAG((UNTAG(f[5]) + UNTAG(f[4])) & M32);
		f[7] = TAG(UNTAG(f[6]) >> 7);
		f[8] = TAG(UNTAG(f[7]) ^ UNTAG(f[6]));
		f[9] = TAG((UNTAG(f[8]) << 3) & M32);
		f[10] = TAG(UNTAG(f[4]) & 5);
		f[11] = TAG(UNTAG(f[9]) | UNTAG(f[10]));
		f[3] = TAG((UNTAG(f[8]) + UNTAG(f[11])) & M32);
		f[4] = TAG((UNTAG(f[4]) + 1) & M32);
		EVENT_CHECK();
	}
	return f[3];
}

/* Unchecked instructions, trees: expression trees stay on the stack (in registers); only s and i in the frame. */
NI oop mix_unchecked_trees(oop seed, oop n0) {
	volatile oop f[8];
	f[0] = seed; f[1] = n0;
	f[2] = TAG(UNTAG(f[1]) & 255); f[3] = f[0]; f[4] = TAG(0);
	while ((int64_t)f[4] < (int64_t)f[2]) {
		oop a = R(TAG((UNTAG(f[3]) * 31) & M32));
		a = R(TAG((UNTAG(a) + UNTAG(f[4])) & M32));
		oop b = R(TAG(UNTAG(a) >> 7));
		a = R(TAG(UNTAG(a) ^ UNTAG(b)));
		b = R(TAG((UNTAG(a) << 3) & M32));
		oop c = R(TAG(UNTAG(f[4]) & 5));
		b = R(TAG(UNTAG(b) | UNTAG(c)));
		f[3] = TAG((UNTAG(a) + UNTAG(b)) & M32);
		f[4] = TAG((UNTAG(f[4]) + 1) & M32);
		EVENT_CHECK();
	}
	return f[3];
}


/* Unchecked instructions, trees, and the wrap put off to where it is needed. */
NI oop mix_unchecked_trees_deferred(oop seed, oop n0) {
	volatile oop f[8];
	f[0] = seed; f[1] = n0;
	f[2] = TAG(UNTAG(f[1]) & 255); f[3] = f[0]; f[4] = TAG(0);
	while ((int64_t)f[4] < (int64_t)f[2]) {
		oop a = R(TAG(UNTAG(f[3]) * 31));
		a = R(TAG((UNTAG(a) + UNTAG(f[4])) & M32));
		oop b = R(TAG(UNTAG(a) >> 7));
		a = R(TAG(UNTAG(a) ^ UNTAG(b)));
		b = R(TAG(UNTAG(a) << 3));
		oop c = R(TAG(UNTAG(f[4]) & 5));
		b = R(TAG(UNTAG(b) | UNTAG(c)));
		f[3] = TAG(UNTAG(a) + UNTAG(b));
		f[4] = TAG(UNTAG(f[4]) + 1);
		EVENT_CHECK();
	}
	return TAG(UNTAG(f[3]) & M32);
}

/* Register temporaries: temporaries in registers inside the loop, values still tagged, one operation at a time. */
NI oop mix_regs_tagged(oop seed, oop n0) {
	oop n = R(TAG(UNTAG(n0) & 255)), s = seed, i = TAG(0);
	while ((int64_t)i < (int64_t)n) {
		oop a = R(TAG((UNTAG(s) * 31) & M32));
		a = R(TAG((UNTAG(a) + UNTAG(i)) & M32));
		oop b = R(TAG(UNTAG(a) >> 7));
		a = R(TAG(UNTAG(a) ^ UNTAG(b)));
		b = R(TAG((UNTAG(a) << 3) & M32));
		oop c = R(TAG(UNTAG(i) & 5));
		b = R(TAG(UNTAG(b) | UNTAG(c)));
		s = R(TAG((UNTAG(a) + UNTAG(b)) & M32));
		i = R(TAG((UNTAG(i) + 1) & M32));
		EVENT_CHECK();
	}
	return s;
}

/* memory reads: n reads of a 32-bit field. today = send + 5 checks; unchecked = one bounds check. */
static uint8_t memory[4096];
volatile uint8_t *volatile memBase = memory;
volatile oop memSize = 4096;
NI oop primRead32(oop rcv, oop index) {
	if (rcv & 7) slow(); if (!(index & 1)) slow();
	volatile uint64_t *hdr = (volatile uint64_t *)&memSize; if ((*hdr >> 60) == 15) slow();
	uint64_t a = UNTAG(index); if (a + 4 > memSize) slow();
	return TAG(*(volatile uint32_t *)(memBase + a));
}
volatile binop sendRead32 = primRead32;
NI oop loop_empty(oop n) { volatile oop f[4]; f[0] = n; f[1] = TAG(0); f[2] = TAG(1);
	while ((int64_t)f[1] < (int64_t)f[0]) { f[1] = TAG(UNTAG(f[1]) + 1); EVENT_CHECK(); } return f[2]; }
NI oop loop_read_today(oop n) { volatile oop f[4]; f[0] = n; f[1] = TAG(0); f[2] = TAG(1);
	while ((int64_t)f[1] < (int64_t)f[0]) { f[2] = sendRead32(0, TAG(16)); f[1] = TAG(UNTAG(f[1]) + 1); EVENT_CHECK(); } return f[2]; }
NI oop loop_read_unchecked(oop n) { volatile oop f[4]; f[0] = n; f[1] = TAG(0); f[2] = TAG(1); f[3] = TAG(16);
	while ((int64_t)f[1] < (int64_t)f[0]) { uint64_t a = UNTAG(f[3]); if (__builtin_expect(a + 4 > memSize, 0)) slow();
		f[2] = TAG(*(volatile uint32_t *)(memBase + a)); f[1] = TAG(UNTAG(f[1]) + 1); EVENT_CHECK(); } return f[2]; }

/* mul64: native, and 64-bit values as two tagged 32-bit halves in frame slots. */
NI uint64_t mul64_native(uint64_t a, uint64_t b) {
	uint64_t p = a * b; int64_t q = (int64_t)a * (int64_t)(b >> 5);
	return p ^ ((uint64_t)q >> 3) ^ (p / (b | 1));
}
volatile oop resultHigh;
#define LD64(h) (((uint64_t)UNTAG(f[h]) << 32) | (uint64_t)UNTAG(f[(h) + 1]))
#define ST64(h, v) do { uint64_t _v = (v); f[h] = TAG(_v >> 32); f[(h) + 1] = TAG(_v & M32); } while (0)
NI oop mul64_pairs(oop ah, oop al, oop bh, oop bl) {
	volatile oop f[24];
	f[0] = ah; f[1] = al; f[2] = bh; f[3] = bl;
	ST64(4, LD64(0) * LD64(2));
	ST64(6, LD64(2) >> 5);
	ST64(8, LD64(0) * LD64(6));
	ST64(10, LD64(8) >> 3);
	ST64(12, LD64(4) ^ LD64(10));
	ST64(14, LD64(2) | 1);
	{ uint64_t d = LD64(14); if (d == 0) slow(); ST64(16, LD64(4) / d); }
	ST64(18, LD64(12) ^ LD64(16));
	resultHigh = f[18];
	return f[19];
}

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e9 + t.tv_nsec; }
#define TIME(label, reps, call) do { double best = 1e18; volatile uint64_t sink = 0; \
	for (int run = 0; run < 5; run++) { double t = now(); for (long k = 0; k < (reps); k++) sink += (call); t = now() - t; if (t < best) best = t; } \
	printf("%-42s %10.2f ns  (result %llu)\n", label, best / (reps), (unsigned long long)sink); } while (0)

int main(void) {
	volatile unsigned seed = 12345, n = 255;
	volatile uint64_t a = 0xFEDCBA9876543210ull, b = 0x123456789ABCDEF7ull;
	printf("check: %u %lld %lld %lld %lld\n", mix_native(seed, n), (long long)UNTAG(mix_today(TAG(seed), TAG(n))),
		(long long)UNTAG(mix_unchecked_slots(TAG(seed), TAG(n))), (long long)UNTAG(mix_unchecked_trees(TAG(seed), TAG(n))),
		(long long)UNTAG(mix_regs_tagged(TAG(seed), TAG(n))));
	printf("check inline: %lld %lld\n", (long long)UNTAG(mix_checked_inline_slots(TAG(seed), TAG(n))), (long long)UNTAG(mix_checked_inline_trees(TAG(seed), TAG(n))));
	{ oop lo = mul64_pairs(TAG(a >> 32), TAG(a & M32), TAG(b >> 32), TAG(b & M32));
	  printf("check mul64: %llx %llx\n", (unsigned long long)mul64_native(a, b), (unsigned long long)((UNTAG(resultHigh) << 32) | UNTAG(lo))); }
	TIME("mix_loop: native", 200000, mix_native(seed, n));
	TIME("mix_loop: today", 200000, mix_today(TAG(seed), TAG(n)));
	TIME("mix_loop: checked inline, slots", 200000, mix_checked_inline_slots(TAG(seed), TAG(n)));
	TIME("mix_loop: checked inline, trees, late wrap", 200000, mix_checked_inline_trees(TAG(seed), TAG(n)));
	TIME("mix_loop: unchecked, slots", 200000, mix_unchecked_slots(TAG(seed), TAG(n)));
	TIME("mix_loop: unchecked, trees", 200000, mix_unchecked_trees(TAG(seed), TAG(n)));
	TIME("mix_loop: unchecked, trees, late wrap", 200000, mix_unchecked_trees_deferred(TAG(seed), TAG(n)));
	TIME("mix_loop: register temporaries", 200000, mix_regs_tagged(TAG(seed), TAG(n)));
	TIME("empty loop, 1e7 rounds", 1, loop_empty(TAG(10000000)));
	TIME("read today, 1e7 rounds", 1, loop_read_today(TAG(10000000)));
	TIME("read unchecked, 1e7 rounds", 1, loop_read_unchecked(TAG(10000000)));
	TIME("mul64: native", 5000000, mul64_native(a, b));
	TIME("mul64: 32-bit pairs in slots", 5000000, mul64_pairs(TAG(a >> 32), TAG(a & M32), TAG(b >> 32), TAG(b & M32)));
	return slowHits;
}
