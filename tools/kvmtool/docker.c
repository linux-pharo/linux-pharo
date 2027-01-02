// SPDX-License-Identifier: MIT
/*
 * docker, for a Linux in the image: hands its arguments to Docker's own
 * program in an ordinary Linux for x86_64, which kvmtool runs on /dev/kvm.
 *
 *   docker run hello-world
 *
 * Docker is a program for a real processor, so it cannot run here. The
 * first call starts the other Linux in the background and waits until its
 * dockerd answers; it stays for the calls after that. The directory of this
 * program, or the one that DOCKER_X86 names, holds what it needs: lkvm, docker-command.txt (kvmtool's arguments, one in each
 * line), vmlinuz, initramfs, disk.squashfs.
 *
 *   docker ... <-- socket --> the one in the background
 *                               <-- TCP --> guest/agent.sh --> docker ...
 *
 * kvmtool's network leads a connection of the guest to 192.168.33.1 to
 * 127.0.0.1 here. The guest keeps connections open that wait for a line:
 * the arguments, quoted for a shell. What comes back is the output, and at
 * the end a byte 0 and the exit status in three digits. Standard input is
 * passed on when one of the arguments is -i.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PORT 2377
#define PLACE "/tmp/docker-x86"
#define TRAILER 4	/* 0, and three digits */

static const struct sockaddr_un place = { .sun_family = AF_UNIX, .sun_path = PLACE ".socket" };

static void stop(const char *what)
{
	fprintf(stderr, "docker: %s: %s\n", what, strerror(errno));
	exit(125);
}

static int write_all(int fd, const char *from, size_t size)
{
	while (size) {
		ssize_t done = write(fd, from, size);

		if (done < 0 && errno == EINTR)
			continue;
		if (done <= 0)
			return -1;
		from += done;
		size -= done;
	}
	return 0;
}

/* kvmtool, with what it and the guest's console print in a file. */
static pid_t start_kvmtool(const char *directory)
{
	static char *arguments[64] = { "./lkvm" }, line[1024];
	int count = 1, log, nothing;
	FILE *file;
	pid_t pid = fork();

	if (pid)
		return pid;
	prctl(PR_SET_PDEATHSIG, SIGTERM);
	if (chdir(directory) || !(file = fopen("docker-command.txt", "r")))
		_exit(127);
	while (count < 63 && fgets(line, sizeof(line), file)) {
		line[strcspn(line, "\n")] = 0;
		arguments[count++] = strdup(line);
	}
	fclose(file);
	nothing = open("/dev/null", O_RDWR);
	log = open(PLACE ".log", O_WRONLY | O_CREAT | O_TRUNC, 0600);
	dup2(nothing, 0);
	dup2(log, 1);
	dup2(log, 2);
	setenv("HOME", "/tmp", 1);
	execv(arguments[0], arguments);
	_exit(127);
}

/* Pass on in both directions until the guest's side ends. */
static void relay(int here, int guest)
{
	struct pollfd fds[2] = { { here, POLLIN, 0 }, { guest, POLLIN, 0 } };
	static char buffer[65536];
	ssize_t got;

	for (;;) {
		if (poll(fds, 2, -1) < 0)
			continue;
		if (fds[1].revents) {
			got = read(guest, buffer, sizeof(buffer));
			if (got <= 0 || write_all(here, buffer, got))
				return;
		}
		if (fds[0].revents) {
			got = read(here, buffer, sizeof(buffer));
			if (got <= 0) {
				if (fds[0].revents & POLLHUP)
					return;	/* the caller has gone */
				fds[0].fd = -1;
			} else if (write_all(guest, buffer, got)) {
				return;
			}
		}
	}
}

/* In the background: join each call to a connection of the guest's. */
static void serve(const char *directory, int calls)
{
	struct sockaddr_in any = { .sin_family = AF_INET, .sin_port = htons(PORT) };
	int guests = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0), one = 1, call, guest, status;
	struct ifreq loopback = { .ifr_name = "lo" };
	struct pollfd wait[1];
	pid_t kvmtool;

	/* The loopback device may still be down. */
	ioctl(guests, SIOCGIFFLAGS, &loopback);
	loopback.ifr_flags |= IFF_UP;
	ioctl(guests, SIOCSIFFLAGS, &loopback);
	any.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	setsockopt(guests, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
	if (guests < 0 || bind(guests, (void *)&any, sizeof(any)) || listen(guests, 16))
		_exit(1);
	kvmtool = start_kvmtool(directory);
	for (;;) {
		wait[0] = (struct pollfd){ calls, POLLIN, 0 };
		poll(wait, 1, 500);
		while ((call = waitpid(-1, &status, WNOHANG)) > 0)
			if (call == kvmtool) {
				unlink(place.sun_path);
				_exit(1);
			}
		if (!wait[0].revents)
			continue;
		call = accept4(calls, NULL, NULL, SOCK_CLOEXEC);
		if (call < 0)
			continue;
		if (fork() == 0) {
			/* Comes when the guest has started; no longer than it takes. */
			wait[0] = (struct pollfd){ guests, POLLIN, 0 };
			if (poll(wait, 1, 180000) == 1 && (guest = accept(guests, NULL, NULL)) >= 0)
				relay(call, guest);
			_exit(0);
		}
		close(call);
	}
}

/* A socket that leads to the one in the background, which may have to start. */
static int call_it(const char *directory)
{
	int calls, call = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	pid_t pid;

	if (connect(call, (void *)&place, sizeof(place)) == 0)
		return call;
	if (access("/dev/kvm", R_OK | W_OK))
		stop("/dev/kvm (docker run --device /dev/kvm gives a container one)");
	unlink(place.sun_path);
	calls = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	if (bind(calls, (void *)&place, sizeof(place)) || listen(calls, 16))
		stop(place.sun_path);
	fprintf(stderr, "docker: starting a Linux for x86_64 on /dev/kvm\n");
	fflush(stderr);
	pid = fork();
	if (pid == 0) {
		int nothing = open("/dev/null", O_RDWR);

		setsid();
		signal(SIGHUP, SIG_IGN);
		dup2(nothing, 0);
		dup2(nothing, 1);
		dup2(nothing, 2);
		serve(directory, calls);
	}
	close(calls);
	if (pid < 0 || connect(call, (void *)&place, sizeof(place)))
		stop("cannot start");
	return call;
}

static int send_arguments(int call, int argc, char **argv)
{
	char *line, *to;
	size_t room = 2;
	int i, result;

	for (i = 1; i < argc; i++)
		room += 4 * strlen(argv[i]) + 3;
	line = to = malloc(room);
	if (!line)
		stop("memory");
	for (i = 1; i < argc; i++) {
		*to++ = '\'';
		for (const char *from = argv[i]; *from; from++) {
			if (*from == '\n') {
				errno = EINVAL;
				stop("a line break in an argument");
			}
			if (*from == '\'')
				to += sprintf(to, "'\\''");
			else
				*to++ = *from;
		}
		*to++ = '\'';
		*to++ = ' ';
	}
	*to++ = '\n';
	result = write_all(call, line, to - line);
	free(line);
	return result;
}

int main(int argc, char **argv)
{
	static char buffer[65536 + TRAILER];
	struct pollfd fds[2] = { { -1, POLLIN, 0 }, { -1, POLLIN, 0 } };
	char directory[1024], *slash;
	size_t kept = 0;
	ssize_t got;
	int i, call;

	signal(SIGPIPE, SIG_IGN);
	/* The directory this program lies in. */
	got = readlink("/proc/self/exe", directory, sizeof(directory) - 1);
	directory[got > 0 ? got : 0] = 0;
	slash = strrchr(got > 0 ? directory : strcpy(directory, argv[0]), '/');
	if (getenv("DOCKER_X86"))
		snprintf(directory, sizeof(directory), "%s", getenv("DOCKER_X86"));
	else if (slash)
		*slash = 0;

	call = call_it(directory);
	if (send_arguments(call, argc, argv))
		stop("the other Linux");
	fds[1].fd = call;
	for (i = 1; i < argc; i++)
		if (!strcmp(argv[i], "-i") || !strcmp(argv[i], "--interactive"))
			fds[0].fd = 0;
	for (;;) {
		if (poll(fds, 2, -1) < 0)
			continue;
		if (fds[0].revents) {
			static char typed[4096];

			got = read(0, typed, sizeof(typed));
			if (got <= 0)
				fds[0].fd = -1;
			else
				write_all(call, typed, got);
		}
		if (!fds[1].revents)
			continue;
		got = read(call, buffer + kept, sizeof(buffer) - kept);
		if (got <= 0)
			break;
		/* The last bytes may be the trailer. */
		kept += got;
		if (kept > TRAILER) {
			write_all(1, buffer, kept - TRAILER);
			memmove(buffer, buffer + kept - TRAILER, TRAILER);
			kept = TRAILER;
		}
	}
	if (kept == TRAILER && !buffer[0])
		return atoi(buffer + 1);
	write_all(1, buffer, kept);
	fprintf(stderr, "docker: the other Linux has gone; %s.log says more\n", PLACE);
	return 125;
}
