// SPDX-License-Identifier: MIT
/*
 * Ask the kernel for what each fragment adds, one line per question:
 *
 *	probe: NAME: ok [detail]
 *	probe: NAME: FAILED: STEP: what errno says
 *
 * It takes the place of /tests in the initramfs, and says first what
 * tools/user/hello.c says. A question the configuration does not answer
 * fails with ENOSYS, ENODEV or the like; that is a result, not an error.
 * One process, no fork: everything here talks to itself.
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/ipc.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/msg.h>
#include <sys/sem.h>
#include <sys/shm.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>

#define main hello_main
#include "../../tools/user/hello.c"
#undef main

static const char *step;
static char detail[128];

/* Name the step, run it, and leave the question when it fails. */
#define TRY(call)	do { step = #call; if ((long)(call) < 0) return -1; } while (0)
#define EXPECT(what)	do { step = #what; errno = 0; if (!(what)) return -1; } while (0)

static int read_line(const char *path, char *line, size_t size)
{
	int fd, n;

	step = path;
	fd = open(path, O_RDONLY);
	if (fd < 0)
		return -1;
	n = read(fd, line, size - 1);
	close(fd);
	if (n < 0)
		return -1;
	line[n] = 0;
	line[strcspn(line, "\n")] = 0;
	return 0;
}

static int count_entries(const char *path)
{
	DIR *directory;
	int n = 0;

	step = path;
	directory = opendir(path);
	if (!directory)
		return -1;
	while (readdir(directory))
		n++;
	closedir(directory);
	return n;
}

static int memory(void)
{
	char *p;

	step = "mmap";
	p = mmap(0, 65536, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (p == MAP_FAILED)
		return -1;
	p[65535] = 1;
	TRY(munmap(p, 65536));
	return 0;
}

static int sleeping(void)
{
	struct timespec t = { 0, 20 * 1000 * 1000 }, a, b;

	TRY(clock_gettime(CLOCK_MONOTONIC, &a));
	TRY(nanosleep(&t, 0));
	TRY(clock_gettime(CLOCK_MONOTONIC, &b));
	sprintf(detail, "20 ms took %ld us",
		(long)(b.tv_sec - a.tv_sec) * 1000000 + (b.tv_nsec - a.tv_nsec) / 1000);
	return 0;
}

static int pipes(void)
{
	struct pollfd ready;
	int ends[2];
	char c;

	TRY(pipe(ends));
	TRY(write(ends[1], "x", 1));
	ready.fd = ends[0];
	ready.events = POLLIN;
	EXPECT(poll(&ready, 1, 100) == 1);
	EXPECT(read(ends[0], &c, 1) == 1 && c == 'x');
	close(ends[0]);
	close(ends[1]);
	return 0;
}

static int proc(void)
{
	static const char *const files[] = { "/proc/version", "/proc/self/stat",
		"/proc/self/maps", "/proc/meminfo", "/proc/mounts", "/proc/interrupts",
		"/proc/loadavg", "/proc/uptime", "/proc/cpuinfo" };
	char line[256];
	unsigned int i;
	int n;

	mkdir("/proc", 0755);
	TRY(mount("proc", "/proc", "proc", 0, 0));
	n = count_entries("/proc");
	if (n < 0)
		return -1;
	for (i = 0; i < sizeof(files) / sizeof(*files); i++)
		if (read_line(files[i], line, sizeof(line)) < 0)
			return -1;
	sprintf(detail, "%d entries", n);
	return 0;
}

static int sysctls(void)
{
	char line[128];

	if (read_line("/proc/sys/kernel/ostype", line, sizeof(line)) < 0)
		return -1;
	strcpy(detail, line);
	return 0;
}

static int sysfs(void)
{
	int n;

	mkdir("/sys", 0755);
	TRY(mount("sysfs", "/sys", "sysfs", 0, 0));
	n = count_entries("/sys");
	if (n < 0 || count_entries("/sys/kernel") < 0 || count_entries("/sys/devices/virtual") < 0)
		return -1;
	sprintf(detail, "%d entries", n);
	return 0;
}

static int tmpfs(void)
{
	char line[16];
	int fd;

	mkdir("/tmp", 0755);
	TRY(mount("tmpfs", "/tmp", "tmpfs", 0, 0));
	TRY(fd = open("/tmp/file", O_CREAT | O_RDWR, 0644));
	TRY(write(fd, "kept", 4));
	close(fd);
	if (read_line("/tmp/file", line, sizeof(line)) < 0)
		return -1;
	EXPECT(!strcmp(line, "kept"));
	return 0;
}

static int devtmpfs(void)
{
	int n;

	mkdir("/dev2", 0755);
	TRY(mount("devtmpfs", "/dev2", "devtmpfs", 0, 0));
	n = count_entries("/dev2");
	if (n < 0)
		return -1;
	TRY(access("/dev2/console", F_OK));
	sprintf(detail, "%d entries", n);
	return 0;
}

#define WAIT_PRIVATE	128	/* FUTEX_WAIT | FUTEX_PRIVATE_FLAG */
#define WAKE_PRIVATE	129

static int futexes(void)
{
	struct timespec t = { 0, 20 * 1000 * 1000 };
	int word = 1;

#ifdef SYS_futex_time64
	step = "futex wake";
	if (syscall(SYS_futex_time64, &word, WAKE_PRIVATE, 1, 0, 0, 0) < 0)
		return -1;
	step = "futex wait until a timeout";
	if (syscall(SYS_futex_time64, &word, WAIT_PRIVATE, 1, &t, 0, 0) != -1 || errno != ETIMEDOUT)
		return -1;
#else
	step = "futex wake";
	if (syscall(SYS_futex, &word, WAKE_PRIVATE, 1, 0, 0, 0) < 0)
		return -1;
	step = "futex wait until a timeout";
	if (syscall(SYS_futex, &word, WAIT_PRIVATE, 1, &t, 0, 0) != -1 || errno != ETIMEDOUT)
		return -1;
#endif
	return 0;
}

static int epolls(void)
{
	struct epoll_event event = { .events = EPOLLIN };
	eventfd_t value;
	int events, ep;

	TRY(events = eventfd(0, 0));
	TRY(ep = epoll_create1(0));
	TRY(epoll_ctl(ep, EPOLL_CTL_ADD, events, &event));
	EXPECT(epoll_wait(ep, &event, 1, 10) == 0);
	TRY(eventfd_write(events, 7));
	EXPECT(epoll_wait(ep, &event, 1, 100) == 1);
	TRY(eventfd_read(events, &value));
	EXPECT(value == 7);
	close(ep);
	close(events);
	return 0;
}

static int timers(void)
{
	struct itimerspec when = { .it_value = { 0, 20 * 1000 * 1000 } };
	struct sigevent quiet = { .sigev_notify = SIGEV_NONE };
	unsigned long long expired;
	timer_t timer;
	int fd;

	TRY(fd = timerfd_create(CLOCK_MONOTONIC, 0));
	TRY(timerfd_settime(fd, 0, &when, 0));
	EXPECT(read(fd, &expired, sizeof(expired)) == sizeof(expired) && expired == 1);
	close(fd);
	TRY(timer_create(CLOCK_MONOTONIC, &quiet, &timer));
	TRY(timer_settime(timer, 0, &when, 0));
	TRY(timer_delete(timer));
	return 0;
}

static int signalfds(void)
{
	struct signalfd_siginfo info;
	sigset_t set;
	int fd;

	sigemptyset(&set);
	sigaddset(&set, SIGUSR1);
	TRY(sigprocmask(SIG_BLOCK, &set, 0));
	TRY(fd = signalfd(-1, &set, 0));
	TRY(kill(getpid(), SIGUSR1));
	EXPECT(read(fd, &info, sizeof(info)) == sizeof(info) && info.ssi_signo == SIGUSR1);
	close(fd);
	return 0;
}

static int inotifies(void)
{
	char events[256];
	int fd, file;

	TRY(fd = inotify_init1(IN_NONBLOCK));
	TRY(inotify_add_watch(fd, "/", IN_CREATE));
	TRY(file = open("/watched", O_CREAT | O_WRONLY, 0644));
	close(file);
	EXPECT(read(fd, events, sizeof(events)) > 0);
	close(fd);
	return 0;
}

static int locks(void)
{
	struct flock lock = { .l_type = F_WRLCK, .l_whence = SEEK_SET, .l_len = 1 };
	int fd;

	TRY(fd = open("/locked", O_CREAT | O_RDWR, 0644));
	TRY(fcntl(fd, F_SETLK, &lock));
	close(fd);
	return 0;
}

static int sysvipc(void)
{
	struct { long type; char text[8]; } message = { 1, "letter" };
	struct sembuf up = { 0, 1, 0 };
	int shm, sem, queue;
	char *shared;

	TRY(sem = semget(IPC_PRIVATE, 1, 0600));
	TRY(semop(sem, &up, 1));
	TRY(semctl(sem, 0, IPC_RMID));
	TRY(queue = msgget(IPC_PRIVATE, 0600));
	TRY(msgsnd(queue, &message, sizeof(message.text), 0));
	message.text[0] = 0;
	EXPECT(msgrcv(queue, &message, sizeof(message.text), 1, 0) == sizeof(message.text));
	EXPECT(!strcmp(message.text, "letter"));
	TRY(msgctl(queue, IPC_RMID, 0));
	TRY(shm = shmget(IPC_PRIVATE, 8192, 0600));
	step = "shmat";
	shared = shmat(shm, 0, 0);
	if (shared == (void *)-1)
		return -1;
	shared[8191] = 1;
	TRY(shmdt(shared));
	TRY(shmctl(shm, IPC_RMID, 0));
	return 0;
}

static int ptys(void)
{
	char text[16], *name;
	int master, slave, n;

	mkdir("/dev/pts", 0755);
	TRY(mount("devpts", "/dev/pts", "devpts", 0, "ptmxmode=0666"));
	mknod("/dev/ptmx", S_IFCHR | 0666, makedev(5, 2));
	TRY(master = open("/dev/ptmx", O_RDWR | O_NOCTTY));
	TRY(unlockpt(master));
	EXPECT((name = ptsname(master)));
	TRY(slave = open(name, O_RDWR | O_NOCTTY));
	TRY(write(master, "typed\n", 6));
	TRY(n = read(slave, text, sizeof(text)));
	EXPECT(n == 6 && !memcmp(text, "typed\n", 6));
	strcpy(detail, name);
	close(slave);
	close(master);
	return 0;
}

/* Copy a file system image to a RAM disk, mount it, read and write in it. */
static int disk(const char *type, const char *image, int minor)
{
	char device[16], where[16], path[32], line[64];
	static char buffer[65536];
	int from, to, n;

	sprintf(device, "/dev/ram%d", minor);
	sprintf(where, "/%s", type);
	mknod(device, S_IFBLK | 0600, makedev(1, minor));
	TRY(from = open(image, O_RDONLY));
	TRY(to = open(device, O_WRONLY));
	while ((n = read(from, buffer, sizeof(buffer))) > 0)
		TRY(write(to, buffer, n));
	TRY(fsync(to));
	close(from);
	close(to);
	mkdir(where, 0755);
	TRY(mount(device, where, type, 0, 0));
	sprintf(path, "%s/readme", where);
	if (read_line(path, line, sizeof(line)) < 0)
		return -1;
	EXPECT(!strcmp(line, "a file on a disk"));
	sprintf(path, "%s/new", where);
	TRY(to = open(path, O_CREAT | O_WRONLY, 0644));
	TRY(write(to, "written", 7));
	TRY(fsync(to));
	close(to);
	TRY(umount(where));
	TRY(mount(device, where, type, 0, 0));
	if (read_line(path, line, sizeof(line)) < 0)
		return -1;
	EXPECT(!strcmp(line, "written"));
	TRY(umount(where));
	return 0;
}

static int ext2(void)
{
	return disk("ext2", "/ext2.img", 0);
}

static int ext4(void)
{
	return disk("ext4", "/ext4.img", 1);
}

static int unix_sockets(void)
{
	char text[8];
	int ends[2];

	TRY(socketpair(AF_UNIX, SOCK_STREAM, 0, ends));
	TRY(write(ends[0], "local", 5));
	EXPECT(read(ends[1], text, sizeof(text)) == 5 && !memcmp(text, "local", 5));
	close(ends[0]);
	close(ends[1]);
	return 0;
}

static int tcp(void)
{
	struct sockaddr_in address = { .sin_family = AF_INET };
	struct ifreq interface = { .ifr_name = "lo" };
	socklen_t size = sizeof(address);
	int listener, client, server;
	char text[8];

	TRY(listener = socket(AF_INET, SOCK_STREAM, 0));
	TRY(ioctl(listener, SIOCGIFFLAGS, &interface));
	interface.ifr_flags |= IFF_UP;
	TRY(ioctl(listener, SIOCSIFFLAGS, &interface));
	address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	TRY(bind(listener, (struct sockaddr *)&address, size));
	TRY(getsockname(listener, (struct sockaddr *)&address, &size));
	TRY(listen(listener, 1));
	TRY(client = socket(AF_INET, SOCK_STREAM, 0));
	TRY(connect(client, (struct sockaddr *)&address, size));
	TRY(server = accept(listener, 0, 0));
	TRY(write(client, "tcp", 3));
	EXPECT(read(server, text, sizeof(text)) == 3 && !memcmp(text, "tcp", 3));
	close(client);
	EXPECT(read(server, text, sizeof(text)) == 0);
	close(server);
	close(listener);
	return 0;
}

/* Last: it gives the rights away. */
static int multiuser(void)
{
	TRY(setgid(1000));
	TRY(setuid(1000));
	EXPECT(getuid() == 1000 && getgid() == 1000);
	return 0;
}

static const struct {
	const char *name;
	int (*ask)(void);
} questions[] = {
	{ "memory", memory },		{ "sleep", sleeping },
	{ "pipe", pipes },		{ "proc", proc },
	{ "sysctl", sysctls },		{ "sysfs", sysfs },
	{ "tmpfs", tmpfs },		{ "devtmpfs", devtmpfs },
	{ "futex", futexes },		{ "epoll", epolls },
	{ "timers", timers },		{ "signalfd", signalfds },
	{ "inotify", inotifies },	{ "locks", locks },
	{ "sysvipc", sysvipc },		{ "pty", ptys },
	{ "ext2", ext2 },		{ "ext4", ext4 },
	{ "unix", unix_sockets },	{ "tcp", tcp },
	{ "multiuser", multiuser },
};

int main(int argc, char **argv)
{
	unsigned int i;

	setvbuf(stdout, 0, _IOLBF, 0);
	hello_main(argc, argv);
	for (i = 0; i < sizeof(questions) / sizeof(*questions); i++) {
		/* The question before the answer: a kernel that stops, stops here. */
		printf("probe: %s?\n", questions[i].name);
		detail[0] = 0;
		errno = 0;
		if (questions[i].ask() < 0)
			printf("probe: %s: FAILED: %s: %s\n", questions[i].name, step,
			       errno ? strerror(errno) : "not what was expected");
		else
			printf("probe: %s: ok %s\n", questions[i].name, detail);
	}
	printf("probe: done\n");
	return 0;
}
