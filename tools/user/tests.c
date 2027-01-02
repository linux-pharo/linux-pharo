// SPDX-License-Identifier: MIT
/*
 * Run the programs of this directory one after the other, each as a
 * child process, and say how each ended; then a script for the busybox
 * shell, and that shell on the console, when the file system has them.
 * This is what the small init becomes when the boot is checked: the
 * lines the programs print are the ones tools/boot/expected-lines.txt
 * asks for.
 *
 *   /tests [PROGRAM...]      (default: all of them that are there)
 */
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

static char *const all[] = {
	"/hello", "/signals", "/jump", "/spawn", "/fork", "/fault",
	"/threads", "/replace", "/alarm", "/echo", "/shell", "/forks", "/faults", "/bin/sh", NULL
};

int main(int argc, char **argv)
{
	char *const *programs = argc > 1 ? argv + 1 : all;
	int count = 0, failed = 0, status;
	pid_t pid;

	for (; *programs; programs++) {
		if (access(*programs, X_OK))
			continue;
		count++;
		pid = vfork();
		if (pid == 0) {
			execl(*programs, *programs, (char *)NULL);
			_exit(127);
		}
		if (pid < 0 || waitpid(pid, &status, 0) != pid) {
			printf("tests: %s could not be started\n", *programs);
			failed++;
		} else if (WIFSIGNALED(status)) {
			printf("tests: %s was ended by signal %d\n", *programs, WTERMSIG(status));
			failed++;
		} else {
			printf("tests: %s exited with %d\n", *programs, WEXITSTATUS(status));
			failed += WEXITSTATUS(status) != 0;
		}
	}
	printf("tests: %d programs, %d failed\n", count, failed);
	return failed != 0;
}
