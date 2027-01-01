// SPDX-License-Identifier: MIT
/*
 * How fast do bytes go from one end of a connection to the other, and how
 * long does one byte take there and back? TCP over the loopback device,
 * an AF_UNIX stream and a pipe, with the same loops. It takes the place of
 * /tests in the initramfs; compiled by the host's compiler it measures the
 * host.
 *
 *	speed [FILTER]		only the tests whose names contain FILTER
 *
 * Names are TRANSPORT-PROCESSES-SIZE. "one" is one process that holds both
 * ends and never sleeps: what the kernel costs without a task switch. "two"
 * has a writer and a reader that block.
 *
 * Environment (the kernel hands unknown words of its command line to init):
 *	speed_ms	milliseconds each test measures (default 2000)
 *	speed_only	the filter, when there is no argument
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define WARM_UP_MS	1000
#define LARGEST		65536
#define ROUNDS		20000

extern char **environ;
static char *self;
static const char *only = "";
static long measure_ms = 2000;
static char out[LARGEST], in[LARGEST];
static unsigned int times[ROUNDS];

enum transport { TCP, UNIX, PIPE };
static const char *const transports[] = { "tcp", "unix", "pipe" };

/* What side a and side b read from and write to. */
struct ends {
	int a_in, a_out, b_in, b_out;
};

static long switches(void)
{
	struct rusage used;

	return getrusage(RUSAGE_SELF, &used) ? 0 : used.ru_nvcsw;
}

static long long now_us(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000000LL + t.tv_nsec / 1000;
}

static void fail(const char *what)
{
	printf("speed: FAILED: %s: %s\n", what, strerror(errno));
	exit(1);
}

static void open_ends(enum transport transport, struct ends *e)
{
	struct sockaddr_in address = { .sin_family = AF_INET };
	socklen_t size = sizeof(address);
	int pair[2], back[2], listener, one = 1;

	if (transport == PIPE) {
		if (pipe(pair) || pipe(back))
			fail("pipe");
		e->a_out = pair[1];
		e->b_in = pair[0];
		e->b_out = back[1];
		e->a_in = back[0];
		return;
	}
	if (transport == UNIX) {
		if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair))
			fail("socketpair");
	} else {
		address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
		listener = socket(AF_INET, SOCK_STREAM, 0);
		if (listener < 0 || bind(listener, (struct sockaddr *)&address, size) ||
		    getsockname(listener, (struct sockaddr *)&address, &size) || listen(listener, 1))
			fail("listen");
		pair[0] = socket(AF_INET, SOCK_STREAM, 0);
		if (pair[0] < 0 || connect(pair[0], (struct sockaddr *)&address, size))
			fail("connect");
		pair[1] = accept(listener, 0, 0);
		if (pair[1] < 0)
			fail("accept");
		close(listener);
		setsockopt(pair[0], IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
		setsockopt(pair[1], IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
	}
	e->a_in = e->a_out = pair[0];
	e->b_in = e->b_out = pair[1];
}

static void close_side(int in_end, int out_end)
{
	close(in_end);
	if (out_end != in_end)
		close(out_end);
}

static void close_ends(struct ends *e)
{
	close_side(e->a_in, e->a_out);
	close_side(e->b_in, e->b_out);
}

/* What this process used of the processor: on a busy host, the time that counts. */
static long long cpu_us(void)
{
	struct rusage used;

	if (getrusage(RUSAGE_SELF, &used))
		return 0;
	return (used.ru_utime.tv_sec + used.ru_stime.tv_sec) * 1000000LL +
	       used.ru_utime.tv_usec + used.ru_stime.tv_usec;
}

static void print_rate(const char *name, long long bytes, long long us, long reads, long long cpu)
{
	printf("speed: %s %lld bytes/s (%lld bytes in %lld us, %ld reads, %lld us of the processor)\n",
	       name, bytes * 1000000 / us, bytes, us, reads, cpu);
	fflush(stdout);
}

/* Over the whole test, with its warm-up: how large the pieces are that TCP makes. */
static void print_segments(const char *name, int fd)
{
	struct tcp_info info;
	socklen_t size = sizeof(info);

	memset(&info, 0, sizeof(info));
	if (getsockopt(fd, IPPROTO_TCP, TCP_INFO, &info, &size) || !info.tcpi_data_segs_out)
		return;
	printf("speed:   %s: %u segments with data, %llu bytes each, %u answered; window %u segments of %u bytes\n",
	       name, info.tcpi_data_segs_out,
	       (unsigned long long)info.tcpi_bytes_acked / info.tcpi_data_segs_out,
	       info.tcpi_segs_in, info.tcpi_snd_cwnd, info.tcpi_snd_mss);
}

static int wanted(const char *name)
{
	if (!strstr(name, only))
		return 0;
	printf("speed: measuring %s\n", name);
	fflush(stdout);
	return 1;
}

/* One process: write once, then read until nothing is left. */
static void rate_one(const char *name, enum transport transport, int size)
{
	long long start, began, end, cpu = 0, got = 0, sent = 0;
	long reads = 0, turns = 0, stalls = 0;
	struct pollfd ready;
	struct ends e;
	int n, warm = 0;

	if (!wanted(name))
		return;
	open_ends(transport, &e);
	fcntl(e.a_out, F_SETFL, O_NONBLOCK);
	fcntl(e.b_in, F_SETFL, O_NONBLOCK);
	start = began = now_us();
	for (;;) {
		n = write(e.a_out, out, size);
		if (n < 0 && errno != EAGAIN)
			fail("write");
		if (n > 0)
			sent += n;
		n = 0;
		while (got < sent) {
			n = read(e.b_in, in, size);
			if (n <= 0)
				break;
			got += n;
			reads++;
		}
		if (n < 0) {
			if (errno != EAGAIN)
				fail("read");
			stalls++;
			ready.fd = e.b_in;
			ready.events = POLLIN;
			poll(&ready, 1, 10);
		}
		if (++turns % 8)
			continue;
		end = now_us();
		if (!warm && end - start >= WARM_UP_MS * 1000) {
			warm = 1;
			began = end;
			cpu = cpu_us();
			sent -= got;
			got = reads = stalls = 0;
		} else if (warm && end - began >= measure_ms * 1000) {
			break;
		}
	}
	print_rate(name, got, end - began, reads, cpu_us() - cpu);
	print_segments(name, e.a_out);
	if (stalls)
		printf("speed:   %ld times nothing to read\n", stalls);
	close_ends(&e);
}

/* The other process gets: its role, its two ends, the two to close, NAME, SIZE, speed_ms. */
static pid_t start_other(const char *role, struct ends *e, const char *name, int size)
{
	char fds[4][12], length[12], ms[12];
	char *arguments[] = { self, (char *)role, fds[0], fds[1], fds[2], fds[3],
			      (char *)name, length, ms, NULL };
	pid_t pid;
	int error;

	sprintf(fds[0], "%d", e->b_in);
	sprintf(fds[1], "%d", e->b_out);
	sprintf(fds[2], "%d", e->a_in);
	sprintf(fds[3], "%d", e->a_out);
	sprintf(length, "%d", size);
	sprintf(ms, "%ld", measure_ms);
	error = posix_spawn(&pid, self, NULL, NULL, arguments, environ);
	if (error) {
		errno = error;
		fail("posix_spawn");
	}
	close_side(e->b_in, e->b_out);
	return pid;
}

/* The reader measures, and ends the test by closing its end. */
static void rate_two(const char *name, enum transport transport, int size)
{
	struct ends e;
	pid_t pid;
	int n;

	if (!wanted(name))
		return;
	open_ends(transport, &e);
	pid = start_other("sink", &e, name, size);
	do
		n = write(e.a_out, out, size);
	while (n > 0);
	print_segments(name, e.a_out);
	close_side(e.a_in, e.a_out);
	waitpid(pid, 0, 0);
}

static int sink(int in_end, const char *name, int size)
{
	long long start, began, end, cpu = 0, got = 0;
	long reads = 0;
	int n, warm = 0;

	start = began = now_us();
	for (;;) {
		n = read(in_end, in, size);
		if (n <= 0)
			fail("read of the sink");
		got += n;
		if (++reads % 8)
			continue;
		end = now_us();
		if (!warm && end - start >= WARM_UP_MS * 1000) {
			warm = 1;
			began = end;
			cpu = cpu_us();
			got = reads = 0;
		} else if (warm && end - began >= measure_ms * 1000) {
			break;
		}
	}
	print_rate(name, got, end - began, reads, cpu_us() - cpu);
	printf("speed:   %s: the reader slept %ld times since it began\n", name, switches());
	return 0;
}

static int smaller_first(const void *a, const void *b)
{
	unsigned int x = *(const unsigned int *)a, y = *(const unsigned int *)b;

	return x < y ? -1 : x > y;
}

static void round_trip(const char *name, enum transport transport)
{
	long long start, before, after;
	struct ends e;
	int n = 0;
	char c = 0, answer;
	pid_t pid;

	if (!wanted(name))
		return;
	open_ends(transport, &e);
	pid = start_other("echo", &e, name, 1);
	start = before = now_us();
	while (n < ROUNDS) {
		c++;
		if (write(e.a_out, &c, 1) != 1 || read(e.a_in, &answer, 1) != 1 || answer != c)
			fail("round trip");
		after = now_us();
		if (after - start >= WARM_UP_MS * 1000)
			times[n++] = after - before;
		if (after - start >= (WARM_UP_MS + measure_ms) * 1000)
			break;
		before = after;
	}
	close_side(e.a_in, e.a_out);
	waitpid(pid, 0, 0);
	qsort(times, n, sizeof(times[0]), smaller_first);
	printf("speed: %s %u us median, %u us 90%%, %u us least, %u us most (%d rounds)\n",
	       name, times[n / 2], times[n * 9 / 10], times[0], times[n - 1], n);
	fflush(stdout);
}

static int echo(int in_end, int out_end)
{
	char c;

	while (read(in_end, &c, 1) == 1)
		if (write(out_end, &c, 1) != 1)
			return 1;
	return 0;
}

static char pattern(unsigned int place)
{
	return place * 2654435761u >> 24;
}

/* 256 KiB whose bytes depend on their place, compared at the other end. */
static void check(enum transport transport)
{
	unsigned int sent = 0, got = 0, size = 256 << 10;
	struct ends e;
	int n, i;

	open_ends(transport, &e);
	while (got < size) {
		for (i = 0; i < 4096; i++)
			out[i] = pattern(sent + i);
		if (write(e.a_out, out, 4096) != 4096)
			fail("write of the check");
		sent += 4096;
		while (got < sent) {
			n = read(e.b_in, in, 4096);
			if (n <= 0)
				fail("read of the check");
			for (i = 0; i < n; i++)
				if (in[i] != pattern(got + i)) {
					printf("speed: FAILED: %s: byte %u is wrong\n", transports[transport], got + i);
					exit(1);
				}
			got += n;
		}
	}
	close_ends(&e);
	printf("speed: %s carries %u bytes unchanged\n", transports[transport], size);
}

/* The loopback device: what it computes and cuts itself, and its MTU. */
struct setting {
	unsigned int command, value;
};

#define GET_RX_CHECKSUM	0x14
#define GET_TX_CHECKSUM	0x16
#define GET_TSO		0x1e
#define SET_TSO		0x1f
#define GET_GSO		0x23
#define SET_GSO		0x24
#define DEVICE_SETTING	0x8946	/* SIOCETHTOOL */

static int lo;

static int lo_setting(unsigned int command, unsigned int value)
{
	struct ifreq interface = { .ifr_name = "lo" };
	struct setting setting = { command, value };

	interface.ifr_data = (void *)&setting;
	return ioctl(lo, DEVICE_SETTING, &interface) ? -errno : (int)setting.value;
}

static void lo_show(void)
{
	struct ifreq interface = { .ifr_name = "lo" };

	ioctl(lo, SIOCGIFMTU, &interface);
	printf("speed: lo: mtu %d, checksum left to the device: sending %d, receiving %d; tso %d, gso %d\n",
	       interface.ifr_mtu, lo_setting(GET_TX_CHECKSUM, 0), lo_setting(GET_RX_CHECKSUM, 0),
	       lo_setting(GET_TSO, 0), lo_setting(GET_GSO, 0));
}

static int lo_set(int mtu, int offload)
{
	struct ifreq interface = { .ifr_name = "lo" };

	interface.ifr_mtu = mtu;
	if (ioctl(lo, SIOCSIFMTU, &interface) || lo_setting(SET_TSO, offload) < 0 ||
	    lo_setting(SET_GSO, offload) < 0)
		return -1;
	lo_show();
	return 0;
}

int main(int argc, char **argv)
{
	static const int sizes[] = { 1024, 16384, 65536 };
	static const int mtus[] = { 1500, 9000, 65536 };
	struct ifreq interface = { .ifr_name = "lo" };
	enum transport t;
	char name[48];
	unsigned int i;

	signal(SIGPIPE, SIG_IGN);
	self = argv[0];
	if (argc == 9) {
		close_side(atoi(argv[4]), atoi(argv[5]));
		measure_ms = atol(argv[8]);
		if (!strcmp(argv[1], "sink"))
			return sink(atoi(argv[2]), argv[6], atoi(argv[7]));
		return echo(atoi(argv[2]), atoi(argv[3]));
	}
	if (getenv("speed_ms"))
		measure_ms = atol(getenv("speed_ms"));
	if (getenv("speed_only"))
		only = getenv("speed_only");
	if (argc > 1)
		only = argv[1];

	lo = socket(AF_INET, SOCK_DGRAM, 0);
	ioctl(lo, SIOCGIFFLAGS, &interface);
	if (!(interface.ifr_flags & IFF_UP)) {
		interface.ifr_flags |= IFF_UP;
		if (ioctl(lo, SIOCSIFFLAGS, &interface))
			fail("lo up");
	}
	lo_show();
	for (t = TCP; t <= PIPE; t++)
		check(t);
	for (t = TCP; t <= PIPE; t++) {
		for (i = 0; i < 3; i++) {
			sprintf(name, "%s-one-%d", transports[t], sizes[i]);
			rate_one(name, t, sizes[i]);
		}
		for (i = 0; i < 3; i++) {
			sprintf(name, "%s-two-%d", transports[t], sizes[i]);
			rate_two(name, t, sizes[i]);
		}
		sprintf(name, "%s-two-trip", transports[t]);
		round_trip(name, t);
	}
	/* What a device that takes one frame at a time would see. */
	for (i = 0; i < 3; i++) {
		if (lo_set(mtus[i], 0)) {
			printf("speed: lo cannot be changed: %s\n", strerror(errno));
			break;
		}
		sprintf(name, "tcp-one-65536-frames-%d", mtus[i]);
		rate_one(name, TCP, 65536);
		sprintf(name, "tcp-two-65536-frames-%d", mtus[i]);
		rate_two(name, TCP, 65536);
	}
	lo_set(65536, 1);
	printf("speed: done\n");
	return 0;
}
