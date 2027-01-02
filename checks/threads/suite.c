// SPDX-License-Identifier: MIT
/*
 * Run each program of NAMES, a test of libc-test, under libc-test's own
 * runtest, which ends it after a minute, and say how it went. Outside it is
 * an ordinary program, inside it is /init.
 */
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

static const char *const names[] = { NAMES };

int main(void)
{
	char path[200];
	int status;
	unsigned int i;
	pid_t pid;

	for (i = 0; i < sizeof(names) / sizeof(*names); i++) {
		snprintf(path, sizeof(path), DIRECTORY "/%s", names[i]);
		pid = fork();
		if (pid == 0) {
			execl(DIRECTORY "/runtest", "runtest", "-t", "60", path, (char *)0);
			_exit(99);
		}
		while (waitpid(pid, &status, 0) != pid) {
		}
		printf("%s %s\n", status ? "FAIL" : "PASS", names[i]);
		fflush(stdout);
	}
	printf("libc-test: done\n");
	return 0;
}
