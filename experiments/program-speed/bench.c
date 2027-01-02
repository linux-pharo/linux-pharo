// SPDX-License-Identifier: MIT
/*
 * Programs of one thread: what each part takes, twelve times, in ms. It is
 * /init; the first rounds also pay for the JIT, and run.sh leaves them out.
 */
#define _GNU_SOURCE
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;
static unsigned int table[1024];
static volatile unsigned int sink;

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static __attribute__((noinline)) unsigned int mix(unsigned int a, unsigned int b)
{
	return (a ^ b) * 31u + (a >> 7);
}

static void calls(void)
{
	unsigned int i, x = 1;

	for (i = 0; i < 1000000; i++)
		x = mix(x, i);
	sink = x;
}

static void words(void)
{
	unsigned int i, round;

	for (round = 0; round < 500; round++)
		for (i = 1; i < 1024; i++)
			table[i] += table[i - 1] + round;
	sink = table[1023];
}

static void heap(void)
{
	void *blocks[64] = { 0 };
	unsigned int i, x = 1;

	for (i = 0; i < 100000; i++) {
		x = x * 1103515245 + 12345;
		free(blocks[x >> 26]);
		blocks[x >> 26] = malloc(16 + (x >> 8 & 255));
	}
	for (i = 0; i < 64; i++)
		free(blocks[i]);
}

static void format(void)
{
	char text[80];
	int i;

	for (i = 0; i < 20000; i++)
		sink += snprintf(text, sizeof(text), "%d %s %08x", i, "text", i * 7);
}

static void put(void)
{
	FILE *file = fopen("/dev/null", "w");
	int i;

	for (i = 0; i < 100000; i++)
		putc(i, file);
	fclose(file);
}

static void system_calls(void)
{
	int i;

	for (i = 0; i < 50000; i++)
		sink += getppid();
}

static char *const quick[] = { "/init", "exit", 0 };

static void with_vfork(void)
{
	int i;
	pid_t pid;

	for (i = 0; i < 100; i++) {
		pid = vfork();
		if (pid == 0) {
			execv(quick[0], quick);
			_exit(9);
		}
		waitpid(pid, NULL, 0);
	}
}

static void with_spawn(void)
{
	int i;
	pid_t pid;

	for (i = 0; i < 100; i++)
		if (!posix_spawn(&pid, quick[0], NULL, NULL, quick, environ))
			waitpid(pid, NULL, 0);
}

static void with_fork(void)
{
	int i;
	pid_t pid;

	for (i = 0; i < 100; i++) {
		pid = fork();
		if (pid == 0)
			_exit(0);
		waitpid(pid, NULL, 0);
	}
}

static void shell(void)
{
	int status = -1;
	pid_t pid = vfork();

	if (pid == 0) {
		execl("/busybox", "sh", "-c",
		      "i=0; while [ $i -lt 3000 ]; do i=$((i+1)); done", (char *)0);
		_exit(9);
	}
	waitpid(pid, &status, 0);
	if (status)
		printf("the shell failed\n");
}

static const struct {
	const char *name;
	void (*run)(void);
} parts[] = {
	{ "calls", calls }, { "words", words }, { "malloc", heap }, { "snprintf", format },
	{ "putc", put }, { "getppid", system_calls }, { "vfork+execve", with_vfork },
	{ "posix_spawn", with_spawn }, { "fork", with_fork }, { "shell-loop", shell },
};

int main(int argc, char **argv)
{
	unsigned int i, round;

	(void)argv;
	if (argc > 1)
		return 0;
	for (round = 0; round < 12; round++)
		for (i = 0; i < sizeof(parts) / sizeof(*parts); i++) {
			double start = now();

			parts[i].run();
			printf("bench: %s %u %.3f\n", parts[i].name, round, now() - start);
		}
	return 0;
}
