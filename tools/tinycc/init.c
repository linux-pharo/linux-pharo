/*
 * The /init of a machine that compiles one thing and hands it out: it runs
 * the commands of /commands one after the other, each as a child, says how
 * each ended and how long it took, and prints the files named there as text
 * that the host turns back into bytes (receive.py).
 *
 * /commands holds one command on a line, words separated by spaces. A line
 * that starts with "send" prints a file, one that starts with "cd" changes
 * the directory. After the last line the machine halts.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/reboot.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define WORDS 64

static long milliseconds(void)
{
	struct timespec now;

	clock_gettime(CLOCK_MONOTONIC, &now);
	return now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

static void run(char **words)
{
	struct rusage use;
	long start = milliseconds();
	int status = 0;
	pid_t child = vfork();

	if (child == 0) {
		execv(words[0], words);
		_exit(127);
	}
	if (child < 0) {
		printf("build: %s: no child: %s\n", words[0], strerror(errno));
		return;
	}
	wait4(child, &status, 0, &use);
	printf("build: %s ended with %d after %ld ms, %ld ms in the program and %ld ms in the kernel\n",
	       words[0], WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status),
	       milliseconds() - start,
	       (long)(use.ru_utime.tv_sec * 1000 + use.ru_utime.tv_usec / 1000),
	       (long)(use.ru_stime.tv_sec * 1000 + use.ru_stime.tv_usec / 1000));
}

/* Base64, 57 bytes on a line, between two lines that name the file. */
static void send(const char *path)
{
	static const char digits[] =
		"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	unsigned char in[57 * 16];
	char out[78 * 16];
	long total = 0;
	ssize_t size;
	int file = open(path, O_RDONLY);

	if (file < 0) {
		printf("build: no file %s: %s\n", path, strerror(errno));
		return;
	}
	printf("build: begin %s\n", path);
	while ((size = read(file, in, sizeof in)) > 0) {
		char *put = out;

		for (ssize_t at = 0; at < size; at += 3) {
			uint32_t group = in[at] << 16 | (at + 1 < size ? in[at + 1] << 8 : 0) |
					 (at + 2 < size ? in[at + 2] : 0);

			*put++ = digits[group >> 18];
			*put++ = digits[group >> 12 & 63];
			*put++ = at + 1 < size ? digits[group >> 6 & 63] : '=';
			*put++ = at + 2 < size ? digits[group & 63] : '=';
			if (at % 57 == 54 || at + 3 >= size)
				*put++ = '\n';
		}
		fwrite(out, 1, put - out, stdout);
		total += size;
	}
	close(file);
	printf("build: end %s, %ld bytes\n", path, total);
}

int main(void)
{
	static char line[4096];
	FILE *commands = fopen("/commands", "r");

	printf("build: started\n");
	while (commands && fgets(line, sizeof line, commands)) {
		char *words[WORDS + 1], *rest = line, *word;
		int count = 0;

		while (count < WORDS && (word = strsep(&rest, " \n")))
			if (*word)
				words[count++] = word;
		words[count] = NULL;
		if (!count)
			continue;
		if (!strcmp(words[0], "send"))
			send(words[1]);
		else if (!strcmp(words[0], "cd")) {
			if (chdir(words[1]))
				printf("build: cd %s: %s\n", words[1], strerror(errno));
		} else
			run(words);
		fflush(stdout);
	}
	printf("build: done\n");
	fflush(stdout);
	reboot(RB_HALT_SYSTEM);
	return 1;
}
