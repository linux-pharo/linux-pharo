// SPDX-License-Identifier: MIT
/*
 * An interrupt for a program that makes no system call: set an alarm for
 * one second and loop until its handler has run. The loop ends only when
 * the timer's interrupt reaches the program between two system calls and
 * the signal is delivered on the way back.
 */
#include <signal.h>
#include <stdio.h>
#include <unistd.h>

static volatile sig_atomic_t rang;

static void on_alarm(int sig)
{
	rang = sig;
}

int main(void)
{
	unsigned long rounds = 0;

	signal(SIGALRM, on_alarm);
	printf("alarm: looping without a system call\n");
	fflush(stdout);
	alarm(1);
	while (!rang)
		rounds++;
	printf("alarm: signal %d ended the loop%s\n", (int)rang,
	       rounds ? " after some rounds" : "");
	return 0;
}
