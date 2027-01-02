// SPDX-License-Identifier: MIT
/*
 * /init of the file system that run.sh packs: run "/kvm events"
 * (tools/kvm/kvm.c), which shows how KVM_IOEVENTFD behaves, then kvmtool in /guest with the
 * lines of guest-command.txt as its arguments, say how long it took, and
 * stop the machine. The machine in the image has no clock that knows the
 * date, which the guest's takes from kvmtool and needs for certificates: it
 * is set to the modification time of that file.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static char *arguments[64] = { "/lkvm" };

static int read_arguments(const char *path)
{
	static char line[1024];
	FILE *file = fopen(path, "r");
	int count = 1;

	if (!file)
		return -1;
	while (count < 63 && fgets(line, sizeof(line), file)) {
		line[strcspn(line, "\n")] = 0;
		arguments[count++] = strdup(line);
	}
	fclose(file);
	return count;
}

int main(void)
{
	struct timespec start, end;
	struct utsname name;
	struct stat file;
	int status = 0;
	pid_t pid;

	mkdir("/tmp", 0777);
	mkdir("/proc", 0755);
	mount("proc", "/proc", "proc", 0, NULL);
	setenv("HOME", "/tmp", 1);
	uname(&name);
	printf("inside: %s %s %s\n", name.sysname, name.release, name.machine);
	if (chdir("/guest") || read_arguments("guest-command.txt") < 0) {
		perror("inside: /guest");
		goto stop;
	}
	if (stat("guest-command.txt", &file) == 0)
		settimeofday(&(struct timeval){ .tv_sec = file.st_mtime }, NULL);
	pid = fork();
	if (pid == 0) {
		execl("/kvm", "/kvm", "events", NULL);
		_exit(127);
	}
	waitpid(pid, &status, 0);
	printf("inside: lkvm");
	for (int i = 1; arguments[i]; i++)
		printf(strchr(arguments[i], ' ') ? " \"%s\"" : " %s", arguments[i]);
	printf("\n");
	fflush(stdout);
	clock_gettime(CLOCK_MONOTONIC, &start);
	pid = fork();
	if (pid == 0) {
		execv(arguments[0], arguments);
		perror("inside: /lkvm");
		_exit(127);
	}
	if (pid < 0 || waitpid(pid, &status, 0) != pid)
		perror("inside: kvmtool");
	clock_gettime(CLOCK_MONOTONIC, &end);
	printf("inside: kvmtool ended with %s %d after %lld ms\n",
	       WIFSIGNALED(status) ? "signal" : "status",
	       WIFSIGNALED(status) ? WTERMSIG(status) : WEXITSTATUS(status),
	       (end.tv_sec - start.tv_sec) * 1000LL +
		       (end.tv_nsec - start.tv_nsec) / 1000000);
stop:
	fflush(stdout);
	reboot(RB_POWER_OFF);
	return 0;
}
