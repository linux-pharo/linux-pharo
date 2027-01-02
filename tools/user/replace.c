// SPDX-License-Identifier: MIT
/*
 * A file that holds another program than it did. The kernel does not read
 * a file again that it started before (arch/pharo/kernel/binfmt.c), so
 * here it has to notice every way to change one: written over, in place
 * and in the same moment, with its old times put back, renamed, removed
 * and made again, on a file system that took the place of another, and
 * with the clock set back. /first and /second, which exit with 1 and 2,
 * are the two programs; their sizes are the same or a few bytes apart.
 * First in the root file system, then on a tmpfs.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define DIRECTORY "/replaced"
#define FILE_A DIRECTORY "/a"
#define FILE_B DIRECTORY "/b"
#define FILE_C DIRECTORY "/c"

static const char *const programs[] = { "", "/first", "/second" };
static int started, wrong, failure;

static int run(const char *path)
{
	int status = -1;
	pid_t pid = vfork();

	if (pid == 0) {
		execl(path, path, (char *)NULL);
		failure = errno;	/* the parent's too, by vfork */
		_exit(127);
	}
	if (pid < 0 || waitpid(pid, &status, 0) != pid || !WIFEXITED(status))
		return -1;
	return WEXITSTATUS(status);
}

static void expect(const char *what, const char *path, int which)
{
	int got = run(path);

	started++;
	if (got == which)
		return;
	wrong++;
	printf("replace: %s: %s exited with %d%s%s, not with %d\n", what, path, got,
	       got == 127 ? ": " : "", got == 127 ? strerror(failure) : "", which);
}

static void copy(const char *from, const char *to, int flags)
{
	char block[4096];
	ssize_t got, size = 0;
	int in = open(from, O_RDONLY);
	int out = open(to, O_WRONLY | O_CREAT | flags, 0755);

	if (in < 0 || out < 0) {
		wrong++;
		printf("replace: %s to %s: %s\n", from, to, strerror(errno));
	}
	while ((got = read(in, block, sizeof(block))) > 0)
		if (write(out, block, got) == got)
			size += got;
		else
			wrong++;
	/* Without O_TRUNC the end of a longer one is still there. */
	ftruncate(out, size);
	close(in);
	close(out);
}

/* The clock of the file times moves once per tick: let it pass the last change. */
static void wait_a_little(void)
{
	struct timespec time = { 0, 40 * 1000 * 1000 };

	nanosleep(&time, NULL);
}

/* Three times, so that the last one is a file the kernel knows. */
static void expect_known(const char *what, const char *path, int which)
{
	wait_a_little();
	expect(what, path, which);
	expect(what, path, which);
	expect(what, path, which);
}

static void move_clock(int seconds)
{
	struct timespec now;

	clock_gettime(CLOCK_REALTIME, &now);
	now.tv_sec += seconds;
	if (clock_settime(CLOCK_REALTIME, &now)) {
		wrong++;
		printf("replace: the clock: %s\n", strerror(errno));
	}
}

static void try_all(const char *where)
{
	struct timespec times[2];
	struct stat before, after;
	int i, which, same = 0;

	started = 0;
	wrong = 0;

	/* As fast as it goes: many of these fall into one tick. */
	memset(&before, 0, sizeof(before));
	for (i = 0; i < 100; i++) {
		which = 1 + i % 2;
		copy(programs[which], FILE_A, O_TRUNC);
		stat(FILE_A, &after);
		same += !memcmp(&after.st_ctim, &before.st_ctim, sizeof(after.st_ctim));
		before = after;
		expect("at once", FILE_A, which);
		expect("at once, again", FILE_A, which);
	}
	if (!same) {
		wrong++;
		printf("replace: no two writes fell into one tick\n");
	}
	for (i = 0; i < 6; i++) {
		which = 1 + i % 2;
		copy(programs[which], FILE_A, i < 3 ? O_TRUNC : 0);
		expect("written over", FILE_A, which);
		expect_known("written over, later", FILE_A, which);
	}

	stat(FILE_A, &before);
	copy("/first", FILE_A, 0);
	times[0] = before.st_atim;
	times[1] = before.st_mtim;
	utimensat(AT_FDCWD, FILE_A, times, 0);
	expect("old times put back", FILE_A, 1);
	expect_known("old times put back, later", FILE_A, 1);

	copy("/second", FILE_B, O_TRUNC);
	expect_known("beside it", FILE_B, 2);
	rename(FILE_A, FILE_C);
	rename(FILE_B, FILE_A);
	rename(FILE_C, FILE_B);
	expect("renamed", FILE_A, 2);
	expect("renamed", FILE_B, 1);
	expect_known("renamed, later", FILE_A, 2);
	expect_known("renamed, later", FILE_B, 1);

	for (i = 0; i < 10; i++) {
		which = 1 + i % 2;
		unlink(FILE_A);
		copy(programs[which], FILE_A, O_TRUNC);
		expect("removed and made again", FILE_A, which);
		if (i >= 5)
			expect_known("removed and made again, later", FILE_A, which);
	}

	/*
	 * The clock starts at 0 here and cannot be set to before the start of
	 * the machine: forward first, and at the end a second is left over.
	 */
	move_clock(7200);
	expect("the clock set forward", FILE_A, 2);
	copy("/first", FILE_A, O_TRUNC);
	expect_known("the clock set forward, written over", FILE_A, 1);
	move_clock(-3600);
	copy("/second", FILE_A, O_TRUNC);
	expect("the clock set back", FILE_A, 2);
	expect_known("the clock set back, later", FILE_A, 2);
	move_clock(-3599);
	expect("the clock set back again", FILE_A, 2);
	copy("/first", FILE_A, O_TRUNC);
	expect("the clock set back again, written over", FILE_A, 1);

	unlink(FILE_A);
	unlink(FILE_B);
	printf("replace: %s: %d programs started, %d wrong\n", where, started, wrong);
}

/* A program that runs cannot be written. */
static void try_running(void)
{
	char byte;
	int ready[2], end[2], fd;
	pid_t pid;

	copy("/replace", FILE_A, O_TRUNC);
	if (pipe(ready) || pipe(end))
		return;
	pid = vfork();
	if (pid == 0) {
		dup2(end[0], 0);
		dup2(ready[1], 1);
		close(end[1]);
		execl(FILE_A, FILE_A, "wait", (char *)NULL);
		_exit(127);
	}
	read(ready[0], &byte, 1);
	fd = open(FILE_A, O_WRONLY);
	printf("replace: a program that runs, opened to be written: %s\n",
	       fd < 0 ? strerror(errno) : "no error");
	close(end[1]);
	waitpid(pid, NULL, 0);
	unlink(FILE_A);
}

int main(int argc, char **argv)
{
	char byte = 'x';
	struct stat before, after;
	int i, same = 0;

	if (argc > 1 && !strcmp(argv[1], "wait")) {
		write(1, &byte, 1);
		return read(0, &byte, 1) != 0;
	}
	mkdir(DIRECTORY, 0755);
	try_all("the root file system");
	try_running();
	if (mount("none", DIRECTORY, "tmpfs", 0, NULL)) {
		printf("replace: no tmpfs: %s\n", strerror(errno));
		return 1;
	}
	try_all("a tmpfs");
	started = 0;
	wrong = 0;
	stat(DIRECTORY, &before);
	for (i = 0; i < 6; i++) {
		umount(DIRECTORY);
		mount("none", DIRECTORY, "tmpfs", 0, NULL);
		stat(DIRECTORY, &after);
		same += after.st_dev == before.st_dev;
		copy(programs[1 + i % 2], FILE_A, O_TRUNC);
		expect("another tmpfs", FILE_A, 1 + i % 2);
		expect_known("another tmpfs, later", FILE_A, 1 + i % 2);
	}
	umount(DIRECTORY);
	rmdir(DIRECTORY);
	printf("replace: %d tmpfs with one device number: %d programs started, %d wrong\n",
	       same, started, wrong);
	return 0;
}
