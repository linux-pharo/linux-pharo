// SPDX-License-Identifier: MIT
/*
 * A second process: vfork with a child that exits, vfork with a child
 * that becomes another program, and posix_spawn. The other program is
 * this one, started with an argument.
 */
#include <spawn.h>
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

/* The child returns from here too: its calls are a copy, not shared. */
static pid_t split(void)
{
	return vfork();
}

int main(int argc, char **argv)
{
	volatile int shared = 1;
	char *arguments[] = { argv[0], "posix_spawn", NULL };
	int status = -1;
	pid_t pid;

	if (argc > 1) {
		printf("spawn: process %d was started by %s\n", (int)getpid(), argv[1]);
		return argv[1][0] == 'v' ? 5 : 6;
	}

	pid = split();
	if (pid == 0) {
		shared = 2;
		_exit(3);
	}
	waitpid(pid, &status, 0);
	printf("spawn: process %d made %d, which exited with %d and left %d in memory\n",
	       (int)getpid(), (int)pid, WEXITSTATUS(status), (int)shared);

	pid = vfork();
	if (pid == 0) {
		execl(argv[0], argv[0], "vfork and execve", (char *)NULL);
		_exit(127);
	}
	waitpid(pid, &status, 0);
	printf("spawn: %d exited with %d\n", (int)pid, WEXITSTATUS(status));

	status = posix_spawn(&pid, argv[0], NULL, NULL, arguments, environ);
	if (status) {
		printf("spawn: posix_spawn failed with %d\n", status);
		return 1;
	}
	waitpid(pid, &status, 0);
	printf("spawn: %d exited with %d\n", (int)pid, WEXITSTATUS(status));
	return 0;
}
