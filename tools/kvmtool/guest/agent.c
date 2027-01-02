// SPDX-License-Identifier: MIT
/*
 * Runs in the Linux for x86_64 and does what docker.c of the Linux in the
 * image asks for: each connection is one run of Docker's own docker, with a
 * terminal or with three pipes (frames.h).
 *
 * kvmtool's network carries connections only from the guest, so they are
 * made here, in advance: four wait for a request at any time.
 *
 * The other Linux shows its files in HOST, by 9P. docker starts in the
 * directory that its caller is in, and a directory that -v names is one of
 * the caller's.
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pty.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#include "../frames.h"

#define HOST "/host"

static char data[FRAME_MAX + 1];
static int ended[2];	/* gets a byte when a child has ended */

static void child_ended(int signal)
{
	int saved = errno;

	(void)signal;
	/* A full pipe says it already. */
	while (write(ended[1], "", 1) < 0 && errno == EINTR)
		continue;
	errno = saved;
}

static int host_is_there(void)
{
	struct stat root, host;

	return !stat("/", &root) && !stat(HOST, &host) && root.st_dev != host.st_dev;
}

/* DIRECTORY:TARGET... as -v takes it; a name of a volume stays what it is. */
static char *volume(const char *what, const char *directory)
{
	char *changed;

	if (what[0] != '/' && what[0] != '.')
		return (char *)what;
	if (asprintf(&changed, "%s%s%s%s", HOST, what[0] == '/' ? "" : directory,
		     what[0] == '/' ? "" : "/", what) < 0)
		_exit(125);
	return changed;
}

/* Whether an option of docker run takes no value, so that the image may follow. */
static int is_flag(const char *option)
{
	static const char *const flags[] = {
		"--detach", "--init", "--interactive", "--no-healthcheck", "--oom-kill-disable",
		"--privileged", "--publish-all", "--quiet", "--read-only", "--rm", "--sig-proxy",
		"--tty", "--use-api-socket",
	};

	if (option[1] != '-') {
		/* -it takes none, -p one, and -p80:80 has it. */
		const char *last = option + 1 + strspn(option + 1, "ditPq");

		return !last[0] || last[1];
	}
	for (size_t i = 0; i < sizeof(flags) / sizeof(flags[0]); i++)
		if (!strcmp(option, flags[i]))
			return 1;
	return !!strchr(option, '=');
}

/* Become docker. */
static void run(char **arguments, int count, const char *directory)
{
	char path[PATH_MAX], *changed;
	int i, first, takes_volumes;

	first = count > 2 && !strcmp(arguments[1], "container") ? 2 : 1;
	takes_volumes = count > first && (!strcmp(arguments[first], "run") || !strcmp(arguments[first], "create"));
	for (i = first + 1; takes_volumes && i < count; i++) {
		char *what = NULL;

		if ((!strcmp(arguments[i], "-v") || !strcmp(arguments[i], "--volume")) && i + 1 < count) {
			i++;
			arguments[i] = volume(what = arguments[i], directory);
		} else if (!strncmp(arguments[i], "-v", 2) && arguments[i][2]) {
			what = arguments[i] + 2;
			if (asprintf(&changed, "-v%s", volume(what, directory)) < 0)
				_exit(125);
			arguments[i] = changed;
		} else if (!strncmp(arguments[i], "--volume=", 9)) {
			what = arguments[i] + 9;
			if (asprintf(&changed, "--volume=%s", volume(what, directory)) < 0)
				_exit(125);
			arguments[i] = changed;
		} else if (arguments[i][0] != '-') {
			break;	/* the image; the rest is its command's */
		} else if (!is_flag(arguments[i])) {
			i++;
		}
		if (what && (what[0] == '/' || what[0] == '.') && !host_is_there()) {
			fprintf(stderr, "docker: -v: the directories of the other Linux are not shared\n");
			_exit(125);
		}
	}
	snprintf(path, sizeof(path), "%s%s", HOST, directory);
	if (chdir(path) && chdir("/root"))
		_exit(125);
	execvp(arguments[0], arguments);
	perror("docker");
	_exit(127);
}

static int status_of(int status)
{
	return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

static void serve(int socket, char *request, size_t size)
{
	static char *arguments[1024] = { "docker" };
	int count = 1, in[2], out[2], errors[2], master = -1, status = 0, letter, running = 1;
	char *at = request, *end = request + size, *terminal, *directory;
	struct pollfd fds[4];
	ssize_t got;
	pid_t pid;

	*end = 0;
	terminal = at;
	at += strlen(at) + 1;
	directory = at < end ? at : "/";
	for (at += strlen(directory) + 1; at < end && count < 1023; at += strlen(at) + 1)
		arguments[count++] = at;

	if (pipe2(ended, O_CLOEXEC | O_NONBLOCK))
		return;
	signal(SIGCHLD, child_ended);
	signal(SIGPIPE, SIG_IGN);
	if (terminal[0] == 't') {
		struct winsize first = { 24, 80, 0, 0 };

		pid = forkpty(&master, NULL, NULL, &first);
		in[1] = out[0] = master;
		errors[0] = -1;
	} else {
		if (pipe2(in, O_CLOEXEC) || pipe2(out, O_CLOEXEC) || pipe2(errors, O_CLOEXEC))
			return;
		pid = fork();
		if (pid == 0) {
			setsid();
			dup2(in[0], 0);
			dup2(out[1], 1);
			dup2(errors[1], 2);
		} else {
			close(in[0]);
			close(out[1]);
			close(errors[1]);
		}
	}
	if (pid == 0) {
		signal(SIGPIPE, SIG_DFL);
		run(arguments, count, directory);
	}

	/* Until docker has ended and all that it wrote has been passed on. */
	fds[0] = (struct pollfd){ socket, POLLIN, 0 };
	fds[1] = (struct pollfd){ out[0], POLLIN, 0 };
	fds[2] = (struct pollfd){ errors[0], POLLIN, 0 };
	fds[3] = (struct pollfd){ ended[0], POLLIN, 0 };
	while (running || fds[1].fd >= 0 || fds[2].fd >= 0) {
		int ready = poll(fds, 4, running ? -1 : 200);

		if (ready < 0)
			continue;
		if (!ready)
			break;	/* somebody else still holds the pipes */
		for (int i = 1; i < 3; i++) {
			if (!fds[i].revents)
				continue;
			got = read(fds[i].fd, data, FRAME_MAX);
			if (got <= 0)
				fds[i].fd = -1;
			else if (send_frame(socket, i == 1 ? OUTPUT : ERRORS, data, got))
				goto gone;
		}
		if (fds[3].revents) {
			while (read(ended[0], data, 16) > 0)
				;
			if (running && waitpid(pid, &status, WNOHANG) == pid)
				running = 0;
		}
		if (!fds[0].revents)
			continue;
		letter = receive_frame(socket, data, &size);
		if (letter < 0)
			goto gone;
		if (letter == INPUT && size) {
			if (in[1] >= 0 && write_all(in[1], data, size) && master < 0) {
				close(in[1]);
				in[1] = -1;
			}
		} else if (letter == INPUT && in[1] >= 0) {
			if (master >= 0) {
				write_all(master, "\004", 1);
			} else {
				close(in[1]);
				in[1] = -1;
			}
		} else if (letter == SIZE && master >= 0 && size == 4) {
			struct winsize new = { 0 };

			memcpy(&new, data, 4);
			ioctl(master, TIOCSWINSZ, &new);
		} else if (letter == SIGNAL && size == 1 && running) {
			kill(-pid, data[0]);
		}
	}
	data[0] = status_of(status);
	send_frame(socket, STATUS, data, 1);
	/*
	 * Let the other side close first: kvmtool's network drops what comes
	 * in one segment with the end of the connection.
	 */
	fds[0].revents = 0;
	while (poll(fds, 1, 5000) == 1 && read(socket, data, FRAME_MAX) > 0)
		;
	return;
gone:
	/* As when a terminal is closed. */
	if (running)
		kill(-pid, SIGHUP);
}

int main(void)
{
	struct sockaddr_in there = { .sin_family = AF_INET, .sin_port = htons(PORT) };
	static char request[FRAME_MAX + 1];
	size_t size;
	int i, fd;

	inet_aton("192.168.33.1", &there.sin_addr);
	signal(SIGCHLD, SIG_IGN);
	for (i = 1; i < 4; i++)
		if (fork() == 0)
			break;
	for (;;) {
		fd = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0);
		if (connect(fd, (void *)&there, sizeof(there)) == 0 &&
		    receive_frame(fd, request, &size) == REQUEST) {
			/* This one waits for the next. */
			if (fork() == 0) {
				serve(fd, request, size);
				_exit(0);
			}
		} else {
			usleep(200000);
		}
		close(fd);
	}
}
