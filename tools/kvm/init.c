// SPDX-License-Identifier: MIT
/*
 * /init of the file system that run.sh packs: say whether the machine has a
 * /dev/kvm, run /kvm in its different ways and /boot, one after the other,
 * and stop the machine.
 */
#include <stdio.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/wait.h>
#include <unistd.h>

static void run(char *const arguments[])
{
	int status;
	pid_t pid;

	fflush(stdout);
	pid = fork();
	if (pid == 0) {
		execv(arguments[0], arguments);
		_exit(127);
	}
	if (pid < 0 || waitpid(pid, &status, 0) != pid)
		printf("init: %s could not be started\n", arguments[0]);
	else if (WIFSIGNALED(status))
		printf("init: %s was ended by signal %d\n", arguments[0], WTERMSIG(status));
	else
		printf("init: %s exited with %d\n", arguments[0], WEXITSTATUS(status));
}

int main(void)
{
	/* Nothing in the initramfs is called kvm: it is the kernel that makes it. */
	if (mount("devtmpfs", "/dev", "devtmpfs", 0, NULL))
		perror("init: /dev");
	if (access("/dev/kvm", F_OK))
		printf("init: this machine has no /dev/kvm\n");
	run((char *[]){ "/kvm", NULL });
	run((char *[]){ "/kvm", "spin", NULL });
	run((char *[]){ "/kvm", "exits", "2000", NULL });
	run((char *[]){ "/boot", "/bzImage", "32", NULL });
	printf("init: done\n");
	fflush(stdout);
	reboot(RB_POWER_OFF);
	return 0;
}
