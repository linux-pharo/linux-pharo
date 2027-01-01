// SPDX-License-Identifier: MIT
/*
 * What it costs a program of a given size to start a child, under the real
 * kernel: vfork and execve, posix_spawn, fork and execve, and fork with a
 * child that exits at once. The parent waits for each child.
 *
 *	spawn-cost BYTES ROUNDS [PROGRAM]	(PROGRAM: what the child becomes; default /bin/true)
 *	spawn-cost BYTES grow			allocate BYTES in pieces of 64 KiB, as a program that grows does
 *
 * BYTES are allocated and written to before anything is timed, so that a
 * fork has them to copy. Prints microseconds for one child, the least and
 * the middle of ROUNDS. Built with the C library like the programs of
 * tools/user.
 */
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

/* The last piece that growing allocated, kept so that the pieces count as used. */
static char *volatile last;

static long long now_us(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1000000LL + ts.tv_nsec / 1000;
}

static int by_value(const void *a, const void *b)
{
	long long x = *(const long long *)a, y = *(const long long *)b;

	return (x > y) - (x < y);
}

static void report(const char *what, unsigned bytes, long long *times, int rounds, int failed)
{
	qsort(times, rounds, sizeof(*times), by_value);
	printf("spawn-cost: %u bytes, %s: least %lld us, middle %lld us, %d of %d failed\n",
	       bytes, what, times[0], times[rounds / 2], failed, rounds);
}

int main(int argc, char **argv)
{
	unsigned bytes = argc > 1 ? strtoul(argv[1], NULL, 0) : 0;
	int rounds = argc > 2 ? atoi(argv[2]) : 20;
	char *program = argc > 3 ? argv[3] : "/bin/true";
	char *arguments[] = { program, NULL };
	long long *times = malloc(rounds * sizeof(*times));
	char *ballast = bytes ? malloc(bytes) : NULL;
	int kind, round, status, failed;
	long long started;
	pid_t pid;

	if (argc > 2 && !strcmp(argv[2], "grow")) {
		unsigned done;

		free(ballast);
		started = now_us();
		for (done = 0; done < bytes; done += 65536) {
			/* volatile: the compiler must not drop what nothing reads */
			char *volatile piece = malloc(65536);

			if (!piece)
				break;
			memset(piece, 1, 65536);
			last = piece;
		}
		printf("spawn-cost: grew to %u of %u bytes in pieces of 64 KiB in %lld us\n",
		       done, bytes, now_us() - started);
		return 0;
	}
	if (!times || (bytes && !ballast))
		return 1;
	if (ballast)
		memset(ballast, 1, bytes);

	for (kind = 0; kind < 4; kind++) {
		failed = 0;
		for (round = 0; round < rounds; round++) {
			status = -1;
			started = now_us();
			switch (kind) {
			case 0:
				pid = vfork();
				if (pid == 0) {
					execve(program, arguments, environ);
					_exit(127);
				}
				break;
			case 1:
				if (posix_spawn(&pid, program, NULL, NULL, arguments, environ))
					pid = -1;
				break;
			case 2:
				pid = fork();
				if (pid == 0) {
					execve(program, arguments, environ);
					_exit(127);
				}
				break;
			default:
				pid = fork();
				if (pid == 0)
					_exit(0);
				break;
			}
			if (pid < 0 || waitpid(pid, &status, 0) != pid || status != 0)
				failed++;
			times[round] = now_us() - started;
		}
		report(kind == 0 ? "vfork and execve" : kind == 1 ? "posix_spawn" :
		       kind == 2 ? "fork and execve" : "fork and exit", bytes, times, rounds, failed);
	}
	return 0;
}
