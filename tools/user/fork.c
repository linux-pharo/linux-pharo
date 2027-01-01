// SPDX-License-Identifier: MIT
/*
 * fork(): a child with a memory of its own. What the child writes to a
 * variable, to the stack and to the heap stays with the child; a pipe
 * brings what it saw to the parent. Then a child that becomes another
 * program, a child of a child, children that run beside the parent, and
 * 200 children one after the other.
 */
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static int variable = 1;

/* The calls between main() and fork(), each with a value in memory. */
static pid_t deep(int depth, int *above)
{
	int here = depth;
	pid_t pid;

	if (depth == 0)
		return fork();
	pid = deep(depth - 1, &here);
	if (here != depth || (above && *above != depth + 1))
		variable = -1;
	return pid;
}

static int wait_for(pid_t pid)
{
	int status = -1;

	if (waitpid(pid, &status, 0) != pid)
		return -1;
	return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

int main(int argc, char **argv)
{
	char *heap = malloc(64);
	char *large = malloc(512 * 1024);
	char text[64] = "";
	volatile int local = 10;
	int fds[2], i, wrong = 0;
	pid_t pid, children[8];
	ssize_t got;

	if (argc > 1) {
		printf("fork: process %d was started by %s\n", (int)getpid(), argv[1]);
		return 5;
	}
	if (!heap || !large || pipe(fds))
		return 1;
	strcpy(heap, "parent");
	memset(large, 'p', 512 * 1024);

	pid = deep(20, NULL);
	if (pid < 0) {
		perror("fork");
		return 1;
	}
	if (pid == 0) {
		variable += 100;
		local += 100;
		strcpy(heap, "child");
		memset(large, 'c', 512 * 1024);
		close(fds[0]);
		dprintf(fds[1], "%d %d %s %c", variable, (int)local, heap, large[512 * 1024 - 1]);
		exit(7);
	}
	close(fds[1]);
	got = read(fds[0], text, sizeof(text) - 1);
	text[got > 0 ? got : 0] = 0;
	close(fds[0]);
	printf("fork: the child saw %s and exited with %d\n", text, wait_for(pid));
	printf("fork: the parent still has %d %d %s %c\n", variable, (int)local, heap,
	       large[512 * 1024 - 1]);

	pid = fork();
	if (pid == 0) {
		execl(argv[0], argv[0], "fork and execve", (char *)NULL);
		_exit(127);
	}
	printf("fork: %d exited with %d\n", (int)pid, wait_for(pid));

	/* A child forks again; each exits with what its own child did, plus 1. */
	pid = fork();
	if (pid == 0) {
		pid = fork();
		if (pid == 0)
			_exit(40);
		_exit(wait_for(pid) + 1);
	}
	printf("fork: a child of a child: %d\n", wait_for(pid));

	/* Eight children at once, each counting in its own copy. */
	for (i = 0; i < 8; i++) {
		children[i] = fork();
		if (children[i] == 0) {
			int round;

			for (round = 0; round < 50; round++) {
				variable += i;
				sched_yield();
			}
			_exit(variable == 1 + 50 * i ? i : 99);
		}
	}
	for (i = 0; i < 8; i++)
		wrong += wait_for(children[i]) != i;
	printf("fork: 8 children at once, %d wrong, the parent has %d\n", wrong, variable);

	wrong = 0;
	for (i = 0; i < 200; i++) {
		pid = fork();
		if (pid == 0)
			_exit(i & 127);
		wrong += pid < 0 || wait_for(pid) != (i & 127);
	}
	printf("fork: 200 children one after the other, %d wrong\n", wrong);
	return 0;
}
