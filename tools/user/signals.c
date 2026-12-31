// SPDX-License-Identifier: MIT
/*
 * Signal handlers under the kernel: a handler that takes the signal's
 * number, one that takes all three arguments, a signal that waits while
 * it is blocked, a handler that is interrupted by another, system calls
 * that a signal ends (pause, ppoll) and one that goes on after the handler
 * (read).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t seen, depth, deepest;
static volatile pid_t sender;
static int channel[2];

static void say(const char *text)
{
	write(1, text, strlen(text));
}

static void on_signal(int sig)
{
	seen = sig;
	say("signals: in the handler\n");
}

static void with_details(int sig, siginfo_t *info, void *context)
{
	seen = info->si_signo == sig && context ? sig : -1;
	sender = info->si_pid;
}

static void write_a_byte(int sig)
{
	seen = sig;
	write(channel[1], "x", 1);
}

static void nested(int sig)
{
	if (++depth > deepest)
		deepest = depth;
	if (sig == SIGUSR1)
		raise(SIGUSR2);
	depth--;
}

int main(void)
{
	struct sigaction action = { 0 };
	struct timespec nap = { 0, 300 * 1000 * 1000 };
	sigset_t set, old;
	int result;
	char byte = 0;

	signal(SIGUSR1, on_signal);
	raise(SIGUSR1);
	printf("signals: raise returned, the handler saw signal %d\n", (int)seen);

	action.sa_sigaction = with_details;
	action.sa_flags = SA_SIGINFO;
	sigaction(SIGUSR2, &action, NULL);
	kill(getpid(), SIGUSR2);
	printf("signals: three arguments, signal %d sent by %s\n", (int)seen,
	       sender == getpid() ? "this process" : "someone else");

	seen = 0;
	sigemptyset(&set);
	sigaddset(&set, SIGUSR1);
	sigprocmask(SIG_BLOCK, &set, &old);
	raise(SIGUSR1);
	printf("signals: blocked, the handler saw %d\n", (int)seen);
	sigprocmask(SIG_SETMASK, &old, NULL);
	printf("signals: unblocked, the handler saw %d\n", (int)seen);

	signal(SIGUSR1, nested);
	signal(SIGUSR2, nested);
	raise(SIGUSR1);
	printf("signals: a handler inside a handler, %d deep\n", (int)deepest);

	signal(SIGALRM, on_signal);
	alarm(1);
	result = pause();
	printf("signals: pause ended with %d (%s) after signal %d\n", result,
	       strerror(errno), (int)seen);

	sigprocmask(SIG_BLOCK, &set, &old);
	signal(SIGUSR1, on_signal);
	raise(SIGUSR1);
	/* Unblocked on the way into the wait, which the handler then ends. */
	result = ppoll(NULL, 0, &nap, &old);
	sigprocmask(SIG_SETMASK, &old, NULL);
	printf("signals: ppoll ended with %d (%s)\n", result,
	       result ? strerror(errno) : "the time was up");

	/* signal() asks for system calls to go on after the handler. */
	pipe(channel);
	signal(SIGALRM, write_a_byte);
	alarm(1);
	result = read(channel[0], &byte, 1);
	printf("signals: read went on after the handler and got %d byte, '%c'\n",
	       result, result == 1 ? byte : '?');
	printf("signals: done\n");
	return 0;
}
