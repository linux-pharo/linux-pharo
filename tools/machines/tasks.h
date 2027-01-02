/* SPDX-License-Identifier: GPL-2.0 */
/*
 * What the agent does itself (agent.c), each in a process of its own: mount
 * a directory of the host, pack and unpack archives for docker cp, and say
 * what a file is and what the machine uses.
 */
#include <stdint.h>

enum task {
	TASK_VOLUME = 'v',
	TASK_PACK = 't',
	TASK_UNPACK = 'x',
	TASK_STAT = 's',
	TASK_USAGE = 'u',
};

/* Do it and answer the exit status. 1: errno is in the last line of the
 * standard error, a number. */
int run_task(enum task task, char **arguments);

void make_directories(char *path);
int make_parents(char *path);
int write_all(int fd, const void *data, uint32_t size);
