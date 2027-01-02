// SPDX-License-Identifier: MIT
/*
 * Programs that do what cannot be done. Each ends with the signal it
 * would end with on any Linux, and nothing else ends with it.
 *
 *   /fault WHAT   do one of them: read, write or call an address outside
 *                 of this process's memory, copy over the end of it, use
 *                 up the stack, divide by zero, get to a trap
 *   /fault        do each of them in a child, next to a child that goes on
 *                 counting; then the cases where the program has a handler,
 *                 and system calls that are given such an address
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

/* The compiler must not see what these are. */
static volatile unsigned long nowhere = 0x7ffffff0;
static volatile unsigned int zero;

static int __attribute__((noinline)) read_there(unsigned long address)
{
	return *(volatile int *)address;
}

static void __attribute__((noinline)) write_there(unsigned long address, int value)
{
	*(volatile int *)address = value;
}

static void __attribute__((noinline)) call_there(unsigned long address)
{
	((void (*)(void))address)();
}

static int __attribute__((noinline)) use_up_the_stack(int depth)
{
	volatile char room[256];

	if (!nowhere)
		return depth;
	room[depth & 255] = depth;
	return use_up_the_stack(depth + 1) + room[depth & 255];
}

/* A system call with the stack pointer below address 0, untouched until then. */
static int __attribute__((noinline)) call_from_a_large_frame(void)
{
	volatile char room[4 << 20];

	if (!nowhere)
		room[zero] = room[zero + 1];
	return getppid() < 0;
}

static int do_it(const char *what)
{
	char small[16] = "";

	if (!strcmp(what, "read"))
		return read_there(nowhere);
	if (!strcmp(what, "write"))
		write_there(nowhere, 1);
	else if (!strcmp(what, "call"))
		call_there(nowhere);
	else if (!strcmp(what, "copy"))
		memcpy((char *)nowhere, small, sizeof(small));
	else if (!strcmp(what, "stack"))
		return use_up_the_stack(0);
	else if (!strcmp(what, "frame"))
		return call_from_a_large_frame();
	else if (!strcmp(what, "divide"))
		return 1000 / zero;
	else if (!strcmp(what, "trap"))
		__builtin_trap();
	return 1;
}

/* How a child ended that does one of them: the signal, or -1. */
static int signal_of(void (*prepare)(void), const char *what)
{
	int status = 0;
	pid_t pid = fork();

	if (pid == 0) {
		if (prepare)
			prepare();
		_exit(do_it(what));
	}
	if (pid < 0 || waitpid(pid, &status, 0) != pid || !WIFSIGNALED(status))
		return -1;
	return WTERMSIG(status);
}

static sigjmp_buf back;
static volatile int handled, last_signal, last_code;
static void *volatile last_address;

static void note(int sig, siginfo_t *info)
{
	handled++;
	last_signal = sig;
	last_code = info->si_code;
	last_address = info->si_addr;
}

static void leave(int sig, siginfo_t *info, void *context)
{
	(void)context;
	note(sig, info);
	siglongjmp(back, 1);
}

/* Map memory until the address is inside of it. */
static void map_it(int sig, siginfo_t *info, void *context)
{
	char *got;

	(void)context;
	note(sig, info);
	do {
		got = mmap(NULL, 65536, PROT_READ | PROT_WRITE,
			   MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
		if (got == MAP_FAILED)
			_exit(1);
	} while (got + 65536 <= (char *)info->si_addr);
}

static void handle_with(void (*handler)(int, siginfo_t *, void *))
{
	struct sigaction action = { 0 };

	action.sa_sigaction = handler;
	action.sa_flags = SA_SIGINFO;
	sigaction(SIGSEGV, &action, NULL);
	sigaction(SIGFPE, &action, NULL);
	sigaction(SIGILL, &action, NULL);
}

static void ignore_it(void)
{
	signal(SIGSEGV, SIG_IGN);
}

static void block_it(void)
{
	sigset_t set;

	sigfillset(&set);
	sigprocmask(SIG_BLOCK, &set, NULL);
}

static void fail_again(int sig)
{
	(void)sig;
	write_there(nowhere, 2);
}

static void handle_with_a_fault(void)
{
	signal(SIGSEGV, fail_again);
}

static void have_no_handler(void)
{
	signal(SIGUSR1, (void (*)(int))nowhere);
	raise(SIGUSR1);
}

int main(int argc, char **argv)
{
	static const struct {
		const char *what;
		int sig;
	} cases[] = {
		{ "read", SIGSEGV }, { "write", SIGSEGV }, { "call", SIGSEGV },
		{ "copy", SIGSEGV }, { "stack", SIGSEGV }, { "frame", SIGSEGV },
		{ "divide", SIGFPE },
		{ "trap", SIGILL },
	};
	static volatile int round;
	unsigned int i;
	int stop[2], count[2], status, counted = 0, got;
	char *end, byte;
	pid_t beside;

	if (argc > 1)
		return do_it(argv[1]);

	/* A process beside them that counts until it is told to stop. */
	if (pipe(stop) || pipe(count))
		return 1;
	beside = fork();
	if (beside == 0) {
		close(stop[1]);
		fcntl(stop[0], F_SETFL, O_NONBLOCK);
		while (read(stop[0], &byte, 1) < 0)
			counted++;
		write(count[1], &counted, sizeof(counted));
		_exit(0);
	}

	for (i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
		got = signal_of(NULL, cases[i].what);
		printf("fault: %s ended with signal %d (%s)%s\n", cases[i].what, got,
		       got > 0 ? strsignal(got) : "none", got == cases[i].sig ? "" : ", WRONG");
	}
	printf("fault: ignoring the signal: %d, blocking it: %d, a handler that fails: %d, one that is not there: %d\n",
	       signal_of(ignore_it, "write"), signal_of(block_it, "write"),
	       signal_of(handle_with_a_fault, "write"),
	       signal_of(have_no_handler, "none"));

	/* A handler that does not return to where it happened, many times. */
	handle_with(leave);
	for (round = 0; round < 100; round++)
		if (!sigsetjmp(back, 1))
			write_there(nowhere, 3);
	printf("fault: a handler left %d times, signal %d, code %d, address %s\n",
	       handled, last_signal, last_code,
	       (unsigned long)last_address == nowhere ? "as used" : "WRONG");
	if (!sigsetjmp(back, 1))
		call_there(nowhere);
	printf("fault: a call to nowhere, handler call %d, signal %d, address %s\n",
	       handled, last_signal, (unsigned long)last_address == nowhere ? "as used" : "WRONG");
	if (!sigsetjmp(back, 1))
		do_it("divide");
	printf("fault: a division by zero, handler call %d, signal %d, code %d\n",
	       handled, last_signal, last_code);

	/* One that makes the address good: the store is done again. */
	handled = 0;
	handle_with(map_it);
	end = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	end += 8 * 1024 * 1024;
	write_there((unsigned long)end, 1234);
	printf("fault: after %d call of a handler that maps memory, %d is there\n",
	       handled, read_there((unsigned long)end));

	/* A system call is not stopped by such an address; it says so. */
	got = write(1, (char *)nowhere, 1);
	printf("fault: write from there: %d, %s\n", got, strerror(errno));
	write(stop[1], "xx", 2);
	got = read(count[0], (char *)nowhere, 1);
	printf("fault: read to there: %d, %s\n", got, strerror(errno));
	got = open((char *)nowhere, O_RDONLY);
	printf("fault: open with a name there: %d, %s\n", got, strerror(errno));
	got = write(1, NULL, 1);
	printf("fault: write from a null pointer: %d, %s\n", got, strerror(errno));

	got = read(count[0], &counted, sizeof(counted));
	waitpid(beside, &status, 0);
	printf("fault: the process beside them %s and exited with %d\n",
	       got == sizeof(counted) && counted > 100 ? "went on" : "STOOD STILL",
	       WIFEXITED(status) ? WEXITSTATUS(status) : -1);
	return 0;
}
