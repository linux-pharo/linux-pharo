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
