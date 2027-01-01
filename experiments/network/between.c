// SPDX-License-Identifier: MIT
/*
 * TCP from one machine to another: how many bytes a second, and how long
 * one byte takes there and back.
 *
 *	between serve			answers until it is killed
 *	between ADDRESS [MS]		measures against a server, MS milliseconds
 *					for each test (default 2000), after half
 *					of that to warm up
 *
 * The first byte of a connection says what it is for: 's', the server reads
 * to the end and answers with the number of bytes it got; 'e', it sends
 * every byte back.
 */
#include <arpa/inet.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define PORT	5001
#define MOST	65536
#define TRIPS	20000

static char buffer[MOST];
static unsigned int trips[TRIPS];

static void fail(const char *what)
{
	perror(what);
	exit(1);
}

static uint64_t microseconds(void)
{
	struct timespec now;

	clock_gettime(CLOCK_MONOTONIC, &now);
	return now.tv_sec * 1000000ull + now.tv_nsec / 1000;
}

static void serve(void)
{
	struct sockaddr_in here = { .sin_family = AF_INET, .sin_port = htons(PORT) };
	int one = 1, listener = socket(AF_INET, SOCK_STREAM, 0);

	setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
	if (bind(listener, (struct sockaddr *)&here, sizeof(here)) || listen(listener, 4))
		fail("listen");
	for (;;) {
		int s = accept(listener, 0, 0);
		uint64_t total = 0;
		ssize_t n;
		char kind;

		if (s < 0)
			fail("accept");
		setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
		if (read(s, &kind, 1) == 1) {
			while ((n = read(s, buffer, sizeof(buffer))) > 0) {
				total += n;
				if (kind == 'e' && write(s, buffer, n) != n)
					break;
			}
			if (kind == 's' && write(s, &total, sizeof(total)) != sizeof(total))
				perror("write");
		}
		close(s);
	}
}

static int connection(const char *address, char kind)
{
	struct sockaddr_in there = { .sin_family = AF_INET, .sin_port = htons(PORT) };
	int one = 1, s = socket(AF_INET, SOCK_STREAM, 0);

	inet_pton(AF_INET, address, &there.sin_addr);
	if (connect(s, (struct sockaddr *)&there, sizeof(there)))
		fail("connect");
	setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
	if (write(s, &kind, 1) != 1)
		fail("write");
	return s;
}

/*
 * Answers tenths of a megabyte (1,000,000 bytes) a second. The time ends
 * when the server has said that it has everything.
 */
static unsigned int stream(const char *address, size_t size, unsigned int ms)
{
	int s = connection(address, 's');
	uint64_t start = microseconds(), sent = 0, got = 0;

	while (microseconds() - start < ms * 1000ull) {
		ssize_t n = write(s, buffer, size);

		if (n < 0)
			fail("write");
		sent += n;
	}
	shutdown(s, SHUT_WR);
	if (read(s, &got, sizeof(got)) != sizeof(got) || got != sent)
		fail("the count of the server");
	start = microseconds() - start;
	close(s);
	return sent * 10 / start;
}

static int compare(const void *a, const void *b)
{
	unsigned int x = *(const unsigned int *)a, y = *(const unsigned int *)b;

	return (x > y) - (x < y);
}

static unsigned int echo(const char *address, unsigned int ms)
{
	int s = connection(address, 'e');
	uint64_t start = microseconds(), now = start, before;
	unsigned int n = 0;

	while (n < TRIPS && now - start < ms * 1000ull) {
		before = now;
		if (write(s, buffer, 1) != 1 || read(s, buffer, 1) != 1)
			fail("echo");
		now = microseconds();
		trips[n++] = now - before;
	}
	close(s);
	qsort(trips, n, sizeof(trips[0]), compare);
	return n;
}

int main(int argc, char **argv)
{
	static const size_t sizes[] = { 1024, 16384, 65536 };
	unsigned int ms, n, i, tenths;

	if (argc < 2)
		return 2;
	if (!strcmp(argv[1], "serve"))
		serve();
	ms = argc > 2 ? atoi(argv[2]) : 2000;
	for (i = 0; i < 3; i++) {
		stream(argv[1], sizes[i], ms / 2);
		tenths = stream(argv[1], sizes[i], ms);
		printf("%s %u bytes at a time: %u.%u MB/s\n", argv[1],
		       (unsigned int)sizes[i], tenths / 10, tenths % 10);
	}
	echo(argv[1], ms / 2);
	n = echo(argv[1], ms);
	printf("%s one byte there and back: median %u us, 90%% %u us, %u trips\n",
	       argv[1], trips[n / 2], trips[n * 9 / 10], n);
	return 0;
}
