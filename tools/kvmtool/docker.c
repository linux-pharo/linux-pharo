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
 * program, or the one that DOCKER_X86 names, holds what it needs: lkvm,
 * docker-command.txt (kvmtool's arguments, one in each line), vmlinuz,
 * initramfs, disk.squashfs.
 *
 *   docker ... <-- socket --> the one in the background
 *                               <-- TCP --> guest/agent.c --> docker ...
 *
 * kvmtool's network leads a connection of the guest to 192.168.33.1 to
 * 127.0.0.1 here, and the guest keeps some open that wait for a request
 * (frames.h). kvmtool also shows the files of this Linux to the other, so
 * docker can take -v and the files of the directory it is called in.
 *
 *   docker x86 stop     end the other Linux, with all that is in it
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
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
#include <termios.h>
#include <time.h>
#include <unistd.h>

#include "frames.h"

#define PLACE "/tmp/docker-x86"

static const struct sockaddr_un place = { .sun_family = AF_UNIX, .sun_path = PLACE ".socket" };

static void stop(const char *what)
{
	fprintf(stderr, "docker: %s: %s\n", what, strerror(errno));
	exit(125);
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

static pid_t kvmtool;

/* The other Linux does not outlive this. What it wrote is in its memory only. */
static void end_it(int signal)
{
	(void)signal;
	unlink(PLACE ".socket");
	unlink(PLACE ".pid");
	if (kvmtool > 0)
		kill(kvmtool, SIGKILL);
	_exit(0);
}

/* In the background: join each call to a connection of the guest's. */
static void serve(const char *directory, int calls)
{
	struct sockaddr_in any = { .sin_family = AF_INET, .sin_port = htons(PORT) };
	int guests = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0), one = 1, call, guest, status;
	struct ifreq loopback = { .ifr_name = "lo" };
	struct pollfd wait[1];
	FILE *file;

	/* The loopback device may still be down. */
	ioctl(guests, SIOCGIFFLAGS, &loopback);
	loopback.ifr_flags |= IFF_UP;
	ioctl(guests, SIOCSIFFLAGS, &loopback);
	any.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	setsockopt(guests, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
	if (guests < 0 || bind(guests, (void *)&any, sizeof(any)) || listen(guests, 16))
		_exit(1);
	kvmtool = start_kvmtool(directory);
	signal(SIGTERM, end_it);
	file = fopen(PLACE ".pid", "w");
	if (file) {
		fprintf(file, "%d\n", getpid());
		fclose(file);
	}
	for (;;) {
		wait[0] = (struct pollfd){ calls, POLLIN, 0 };
		poll(wait, 1, 500);
		while ((call = waitpid(-1, &status, WNOHANG)) > 0)
			if (call == kvmtool) {
				kvmtool = 0;
				end_it(0);
			}
		if (!wait[0].revents)
			continue;
		call = accept4(calls, NULL, NULL, SOCK_CLOEXEC);
		if (call < 0)
			continue;
		if (fork() == 0) {
			signal(SIGTERM, SIG_DFL);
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

static int send_request(int call, int terminal, int argc, char **argv)
{
	static char request[FRAME_MAX];
	size_t size = 0;
	int i;

	size += sprintf(request, "%s", terminal ? "t" : "-") + 1;
	if (!getcwd(request + size, PATH_MAX))
		strcpy(request + size, "/");
	size += strlen(request + size) + 1;
	for (i = 1; i < argc; i++) {
		size_t length = strlen(argv[i]) + 1;

		if (size + length > sizeof(request)) {
			errno = E2BIG;
			stop("arguments");
		}
		memcpy(request + size, argv[i], length);
		size += length;
	}
	return send_frame(call, REQUEST, request, size);
}

static struct termios before;
static int terminal, happened[2];

static void put_back(void)
{
	if (terminal)
		tcsetattr(0, TCSADRAIN, &before);
}

static void note_signal(int signal)
{
	char number = signal;
	int saved = errno;

	while (write(happened[1], &number, 1) < 0 && errno == EINTR)
		continue;
	errno = saved;
}

static void send_size(int call)
{
	struct winsize now;
	unsigned short both[2];

	if (!terminal || ioctl(0, TIOCGWINSZ, &now))
		return;
	both[0] = now.ws_row;
	both[1] = now.ws_col;
	send_frame(call, SIZE, both, 4);
}

/*
 * Whether docker would read standard input. Without a terminal nothing else
 * may take it from a script that calls docker.
 */
static int reads_input(int argc, char **argv)
{
	for (int i = 1; i < argc; i++) {
		const char *what = argv[i];

		if (!strcmp(what, "-") || !strcmp(what, "--interactive") || !strcmp(what, "--password-stdin") ||
		    (i < 3 && (!strcmp(what, "load") || !strcmp(what, "import"))))
			return 1;
		if (what[0] == '-' && strchr(what, 'i') && strspn(what + 1, "ditPq") == strlen(what + 1))
			return 1;
	}
	return 0;
}

static int stop_the_other(void)
{
	FILE *file = fopen(PLACE ".pid", "r");
	int pid;

	if (!file || fscanf(file, "%d", &pid) != 1 || kill(pid, SIGTERM)) {
		fprintf(stderr, "docker: no other Linux runs\n");
		return 1;
	}
	return 0;
}

int main(int argc, char **argv)
{
	static char buffer[FRAME_MAX];
	static const int signals[] = { SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGWINCH };
	struct pollfd fds[3];
	char directory[1024], *slash, number;
	size_t size;
	ssize_t got;
	int call, letter, i;

	if (argc == 3 && !strcmp(argv[1], "x86") && !strcmp(argv[2], "stop"))
		return stop_the_other();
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
	terminal = isatty(0) && isatty(1) && !tcgetattr(0, &before);
	if (send_request(call, terminal, argc, argv))
		stop("the other Linux");
	send_size(call);
	if (pipe2(happened, O_CLOEXEC | O_NONBLOCK))
		stop("pipe");
	for (i = 0; i < (int)(sizeof(signals) / sizeof(signals[0])); i++)
		signal(signals[i], note_signal);
	if (terminal) {
		struct termios raw = before;

		cfmakeraw(&raw);
		atexit(put_back);
		tcsetattr(0, TCSADRAIN, &raw);
	}
	fds[0] = (struct pollfd){ 0, POLLIN, 0 };
	if (!terminal && !reads_input(argc, argv)) {
		fds[0].fd = -1;
		send_frame(call, INPUT, "", 0);
	}
	fds[1] = (struct pollfd){ call, POLLIN, 0 };
	fds[2] = (struct pollfd){ happened[0], POLLIN, 0 };
	for (;;) {
		if (poll(fds, 3, -1) < 0)
			continue;
		if (fds[2].revents)
			while (read(happened[0], &number, 1) == 1) {
				if (number == SIGWINCH)
					send_size(call);
				else
					send_frame(call, SIGNAL, &number, 1);
			}
		if (fds[0].revents) {
			got = read(0, buffer, 4096);
			if (got <= 0) {
				fds[0].fd = -1;
				got = 0;
			}
			send_frame(call, INPUT, buffer, got);
		}
		if (!fds[1].revents)
			continue;
		letter = receive_frame(call, buffer, &size);
		if (letter == OUTPUT || letter == ERRORS)
			write_all(letter == OUTPUT ? 1 : 2, buffer, size);
		else if (letter == STATUS && size == 1)
			return (unsigned char)buffer[0];
		else if (letter < 0)
			break;
	}
	put_back();
	fprintf(stderr, "docker: the other Linux has gone; %s.log says more\n", PLACE);
	return 125;
}
