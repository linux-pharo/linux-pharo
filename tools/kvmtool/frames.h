/* SPDX-License-Identifier: MIT */
/*
 * What docker.c, in the Linux in the image, and guest/agent.c, in the Linux
 * for x86_64, say to each other: frames of a letter, a length of 32 bits,
 * the least byte first, and that many bytes.
 *
 * From docker.c, REQUEST first:
 *   REQUEST  strings, each with its 0: "t" when there is a terminal and
 *            "-" when not, the working directory, the arguments of docker
 *   INPUT    standard input; with no bytes: its end
 *   SIZE     of the terminal: rows, columns, 16 bits each
 *   SIGNAL   one byte, its number
 * From agent.c:
 *   OUTPUT, ERRORS
 *   STATUS   one byte, and nothing after it
 */
#ifndef FRAMES_H
#define FRAMES_H

#include <errno.h>
#include <unistd.h>

#define PORT 2377

enum {
	REQUEST = 'r', INPUT = 'i', SIZE = 'w', SIGNAL = 's',
	OUTPUT = 'o', ERRORS = 'e', STATUS = 'x',
};

#define FRAME_MAX 65536

static inline int write_all(int fd, const void *from, size_t size)
{
	const char *at = from;

	while (size) {
		ssize_t done = write(fd, at, size);

		if (done < 0 && errno == EINTR)
			continue;
		if (done <= 0)
			return -1;
		at += done;
		size -= done;
	}
	return 0;
}

static inline int read_all(int fd, void *to, size_t size)
{
	char *at = to;

	while (size) {
		ssize_t done = read(fd, at, size);

		if (done < 0 && errno == EINTR)
			continue;
		if (done <= 0)
			return -1;
		at += done;
		size -= done;
	}
	return 0;
}

static inline int send_frame(int fd, int letter, const void *data, size_t size)
{
	unsigned char head[5] = { letter, size, size >> 8, size >> 16, size >> 24 };

	return write_all(fd, head, 5) || write_all(fd, data, size) ? -1 : 0;
}

/* The letter, or -1 at the end; the bytes go to @data, which has FRAME_MAX. */
static inline int receive_frame(int fd, void *data, size_t *size)
{
	unsigned char head[5];

	if (read_all(fd, head, 5))
		return -1;
	*size = head[1] | head[2] << 8 | head[3] << 16 | (size_t)head[4] << 24;
	if (*size > FRAME_MAX || read_all(fd, data, *size))
		return -1;
	return head[0];
}

#endif
