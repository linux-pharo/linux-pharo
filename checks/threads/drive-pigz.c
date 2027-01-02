// SPDX-License-Identifier: MIT
/*
 * Compress a file with three threads of pigz, take it apart again, compress
 * it with one thread, and print the size and a checksum of each file.
 * Outside it is an ordinary program, inside it is /init.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static void run(char *const *arguments)
{
	struct timespec before, after;
	int status = -1;
	pid_t pid;

	clock_gettime(CLOCK_MONOTONIC, &before);
	pid = vfork();
	if (pid == 0) {
		execv(PIGZ, arguments);
		_exit(99);
	}
	waitpid(pid, &status, 0);
	clock_gettime(CLOCK_MONOTONIC, &after);
	printf("time: %ld ms\n", (long)((after.tv_sec - before.tv_sec) * 1000 +
					(after.tv_nsec - before.tv_nsec) / 1000000));
	printf("pigz: %s %s ended with %d\n", arguments[1], arguments[2], status);
}

/* FNV-1a, 64 bits. */
static void sum(const char *name)
{
	unsigned long long hash = 14695981039346656037ull;
	FILE *file = fopen(name, "r");
	long size = 0;
	int c;

	while (file && (c = getc(file)) != EOF) {
		hash = (hash ^ c) * 1099511628211ull;
		size++;
	}
	if (file)
		fclose(file);
	printf("pigz: %s has %ld bytes, %016llx\n", name, size, hash);
}

int main(void)
{
	if (chdir(DIRECTORY))
		return 1;
	sum("input");
	run((char *const[]){ "pigz", "-p", "3", "-b", "128", "-k", "-n", "-f", "input", 0 });
	sum("input.gz");
	run((char *const[]){ "pigz", "-d", "-p", "3", "-k", "-f", "input.gz", 0 });
	sum("input");
	run((char *const[]){ "pigz", "-p", "1", "-b", "128", "-k", "-n", "-f", "input", 0 });
	sum("input.gz");
	return 0;
}
