// SPDX-License-Identifier: MIT
/*
 * setjmp and longjmp: back from several calls deep, again and again from
 * a loop, and out of a signal handler with the signal mask put back.
 */
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>

static jmp_buf place;
static sigjmp_buf outside;

static int descend(int levels, int value)
{
	char room[64];

	room[0] = (char)levels;
	if (levels == 0)
		longjmp(place, value);
	return descend(levels - 1, value) + room[0];
}

/* More values than a method has temporaries, computed before setjmp and used
   after longjmp, with other values computed in between. */
static volatile unsigned source[64];

#define EIGHT(M, p) M(p##0) M(p##1) M(p##2) M(p##3) M(p##4) M(p##5) M(p##6) M(p##7)
#define ALL(M) EIGHT(M, 0) EIGHT(M, 1) EIGHT(M, 2) EIGHT(M, 3) \
	EIGHT(M, 4) EIGHT(M, 5) EIGHT(M, 6) EIGHT(M, 7)
#define KEEP(n) unsigned a##n = source[0##n];
#define OTHER(n) unsigned b##n = source[0##n] + 1000;
#define USE(n) source[0##n] = b##n;
#define ADD(n) sum += a##n;

static __attribute__((noinline)) unsigned many_values(void)
{
	unsigned sum = 0;

	ALL(KEEP)
	if (setjmp(place) == 0) {
		ALL(OTHER)
		ALL(USE)
		longjmp(place, 1);
	}
	ALL(ADD)
	return sum;
}

static void leave(int sig)
{
	siglongjmp(outside, sig);
}

int main(void)
{
	volatile int rounds = 0;
	int kept = 40, result;
	sigset_t mask;

	result = setjmp(place);
	printf("jump: setjmp returned %d\n", result);
	if (result == 0)
		descend(5, 7);

	kept += 2;
	while ((result = setjmp(place)) < 3) {
		rounds++;
		descend(result, result + 1);
	}
	printf("jump: %d jumps from a loop, a local variable is still %d\n",
	       (int)rounds, kept);

	for (result = 0; result < 64; result++)
		source[result] = result;
	printf("jump: the sum of 64 values kept across a jump is %u\n", many_values());

	signal(SIGUSR1, leave);
	result = sigsetjmp(outside, 1);
	if (result == 0) {
		raise(SIGUSR1);
		printf("jump: the handler did not run\n");
		return 1;
	}
	sigprocmask(SIG_SETMASK, NULL, &mask);
	printf("jump: out of the handler of signal %d, which is %s\n", result,
	       sigismember(&mask, SIGUSR1) ? "still blocked" : "not blocked any more");
	return 0;
}
