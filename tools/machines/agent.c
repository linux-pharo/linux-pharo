// SPDX-License-Identifier: GPL-2.0
/*
 * The first program of a guest that the hypervisor gives a command: it
 * starts programs, each on a terminal or on pipes of its own, and carries
 * what they read and write over the one console of the machine. The other
 * end is LPAgentLink in src/LinuxPharo-Hypervisor.
 *
 * Both ends send frames: the byte 0xff, a byte that says what it is, the
 * number of the program (16 bits) and the length of what follows (32 bits),
 * low byte first. The kernel writes its messages to the same console; they
 * are ASCII, so whatever stands between two frames is the kernel's.
 *
 *   to the agent
 *     R  run: struct run, then the working directory, the user, the
 *        arguments and the environment, each ending in a zero byte
 *     I  input for the program; with a length of 0, the end of its input
 *     W  the size of its terminal: rows and columns, 16 bits each
 *     K  a signal for it: one byte
 *     L  listen at the Unix socket whose path this is; it is a program that
 *        never ends
 *   from the agent
 *     H  the agent is there
 *     S  the program has been started
 *     O  the program wrote this to its standard output, or its terminal
 *     E  the program wrote this to its standard error
 *     A  so many bytes of its input have been taken (32 bits). The other
 *        end never has more than INPUT_ROOM bytes under way
 *     X  the program has ended: its exit status, one byte, or 128 plus the
 *        number of the signal. Everything it wrote has been sent before
 *     N  somebody has connected to a socket: the number of the socket, 16
 *        bits. The number of the frame is from now on the connection's,
 *        which is as good as a program's: O is what the client sends, I what
 *        it gets, X says that both have ended
 *     Z  the client of a connection sends nothing more
 *     F  the program could not be started: at what (a letter of enum step)
 *        and why (errno), a byte each
 *
 * Instead of a program it can be a task that the agent does itself, in a
 * process of its own (tasks.h).
 *
 * The first program that is no task is the command of the guest. It is
 * process 1 of a PID namespace, in which all that come after it run too, as
 * in a container: it gets only the signals that it handles, and when it
 * ends, so does everything. The agent ends with its status, and with the
 * agent the machine.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <poll.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

#include "tasks.h"

#define CONSOLE 0
#define MARK 0xff
#define HEADER 8
#define INPUT_ROOM 16384
/* A frame that one write() hands to the console in one piece. */
#define OUTPUT_PIECE 2000
#define PROGRAMS 256

struct run {
	uint8_t terminal;
	uint8_t input;
	uint8_t task;		/* enum task, or 0 */
	uint8_t unused;
	uint16_t rows;
	uint16_t columns;
	uint16_t arguments;
};

enum step {
	AT_MEMORY = 'm',	/* no room, or no terminal or pipe left */
	AT_DIRECTORY = 'd',
	AT_EXECUTION = 'x',
	AT_A_DIRECTORY = 'i',	/* what should be executed is one */
	AT_USER = 'u',		/* there is none of this name */
	AT_GROUP = 'g',
};

struct program {
	struct program *next;
	unsigned int number;
	pid_t pid;
	int terminal;		/* whether the three are one terminal */
	int input;		/* -1 when closed; so are the others */
	int output;
	int error;
	int starting;		/* ends when the program is executed */
	int input_ended;
	int listens;		/* output is a socket that is listened at */
	int connection;
	int ended;
	int status;
	unsigned int from, to;	/* what is there of pending */
	uint8_t pending[INPUT_ROOM];
};

static struct program *programs;
static struct program *command;

static void send_frame(int kind, unsigned int number, const void *data, unsigned int size)
{
	uint8_t frame[HEADER + OUTPUT_PIECE];
	const uint8_t *from = frame;
	unsigned int left = HEADER + size;
	ssize_t count;

	frame[0] = MARK;
	frame[1] = kind;
	frame[2] = number;
	frame[3] = number >> 8;
	frame[4] = size;
	frame[5] = size >> 8;
	frame[6] = frame[7] = 0;
	memcpy(frame + HEADER, data, size);
	while (left) {
		count = write(CONSOLE, from, left);
		if (count < 0) {
			if (errno == EINTR)
				continue;
			_exit(255);
		}
		from += count;
		left -= count;
	}
}

static void send_failure(unsigned int number, enum step step, int reason)
{
	uint8_t data[2] = { step, reason };

	send_frame('F', number, data, sizeof(data));
}

static void close_end(int *fd)
{
	if (*fd >= 0)
		close(*fd);
	*fd = -1;
}

/* Input and output of a terminal are one descriptor. */
static void close_input(struct program *program)
{
	/* The descriptor of its output is another, of the same socket. */
	if (program->connection && program->input >= 0)
		shutdown(program->input, SHUT_WR);
	if (program->input == program->output)
		program->input = -1;
	else
		close_end(&program->input);
}

static void forget(struct program *program)
{
	struct program **link = &programs;

	while (*link != program)
		link = &(*link)->next;
	*link = program->next;
	close_input(program);
	close_end(&program->output);
	close_end(&program->error);
	close_end(&program->starting);
	free(program);
}

static struct program *program_numbered(unsigned int number)
{
	struct program *program = programs;

	while (program && program->number != number)
		program = program->next;
	return program;
}

static struct program *new_program(unsigned int number)
{
	struct program *program = calloc(1, sizeof(*program));

	if (!program)
		return NULL;
	program->number = number;
	program->input = program->output = program->error = program->starting = -1;
	program->next = programs;
	programs = program;
	return program;
}

/*
 * In the child, until it executes the program: where it tells why it cannot.
 * The agent does not wait for it, and looks at no file itself. They may be on
 * a volume, whose server is reached only through the agent.
 */
static int starting = -1;

static void fail(enum step step)
{
	uint8_t why[2] = { step, errno };

	if (write(starting, why, sizeof(why)) < 0)
		_exit(255);
	_exit(127);
}

static void execute(char **arguments, char **environment)
{
	char path[4096];
	const char *search = "", *end;
	struct stat status;
	size_t length, size = strlen(arguments[0]) + 1;
	int reason = ENOENT;
	char **each;

	if (strchr(arguments[0], '/')) {
		execve(arguments[0], arguments, environment);
		reason = errno;
		if (reason == EACCES && !stat(arguments[0], &status) && S_ISDIR(status.st_mode))
			fail(AT_A_DIRECTORY);
		errno = reason;
		fail(AT_EXECUTION);
	}
	for (each = environment; *each; each++)
		if (!strncmp(*each, "PATH=", 5))
			search = *each + 5;
	for (; *arguments[0]; search = end + 1) {
		end = strchrnul(search, ':');
		length = end - search;
		if (length + 1 + size <= sizeof(path)) {
			memcpy(path, search, length);
			/* An empty entry is the working directory. */
			if (length)
				path[length++] = '/';
			memcpy(path + length, arguments[0], size);
			if (!stat(path, &status) && !S_ISDIR(status.st_mode)) {
				execve(path, arguments, environment);
				if (errno != ENOENT)
					reason = errno;
			}
		}
		if (!*end)
			break;
	}
	errno = reason;
	fail(AT_EXECUTION);
}

/* Who a program runs as. */
struct user {
	uid_t uid;
	gid_t gid;
	int count;
	gid_t groups[64];
	char home[256];		/* HOME=... */
};

/* The line of a file such as /etc/passwd whose field is text, or whose third
 * one is when that is a number; cut into its fields. The file is at most as
 * long as the buffer. */
static int find_line(const char *path, const char *text, char **fields, int count)
{
	static char buffer[65536];
	char *line, *next, *at;
	int fd, i, number = *text && !text[strspn(text, "0123456789")];
	ssize_t size;

	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return 0;
	size = read(fd, buffer, sizeof(buffer) - 1);
	close(fd);
	buffer[size < 0 ? 0 : size] = 0;
	for (line = buffer; *line; line = next) {
		next = strchrnul(line, '\n');
		if (*next)
			*next++ = 0;
		for (i = 0, at = line; i < count; i++) {
			fields[i] = at;
			at = strchrnul(at, ':');
			if (*at)
				*at++ = 0;
		}
		if (!strcmp(fields[0], text) || (number && !strcmp(fields[2], text)))
			return 1;
	}
	return 0;
}

/* The groups of /etc/group that name is a member of. */
static void find_groups(struct user *user, const char *name)
{
	static char buffer[65536];
	size_t length = strlen(name);
	char *line, *next, *at;
	ssize_t size;
	int fd;

	fd = open("/etc/group", O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return;
	size = read(fd, buffer, sizeof(buffer) - 1);
	close(fd);
	buffer[size < 0 ? 0 : size] = 0;
	for (line = buffer; *line; line = next) {
		next = strchrnul(line, '\n');
		if (*next)
			*next++ = 0;
		at = strrchr(line, ':');
		while (at && *at) {
			at++;
			if (!strncmp(at, name, length) && (!at[length] || at[length] == ',')) {
				at = strchr(line, ':');
				at = at ? strchr(at + 1, ':') : NULL;
				if (at && user->count < 64)
					user->groups[user->count++] = strtoul(at + 1, NULL, 10);
				break;
			}
			at = strchr(at, ',');
		}
	}
}

/* USER or USER:GROUP, names or numbers; empty for root. */
static int find_user(char *text, struct user *user)
{
	char *group = strchr(text, ':'), *fields[6];

	memset(user, 0, sizeof(*user));
	/* The first is the group of the user itself, known below. */
	user->count = 1;
	strcpy(user->home, "HOME=/");
	if (group)
		*group++ = 0;
	if (!*text)
		text = "0";
	if (find_line("/etc/passwd", text, fields, 6)) {
		user->uid = strtoul(fields[2], NULL, 10);
		user->gid = strtoul(fields[3], NULL, 10);
		if (*fields[5])
			strncpy(user->home + 5, fields[5], sizeof(user->home) - 6);
		if (!group)
			find_groups(user, fields[0]);
	} else if (!text[strspn(text, "0123456789")]) {
		user->uid = strtoul(text, NULL, 10);
		/* A file system without /etc/passwd. */
		if (!user->uid)
			strcpy(user->home, "HOME=/root");
	} else {
		return AT_USER;
	}
	if (group && *group) {
		if (find_line("/etc/group", group, fields, 3))
			user->gid = strtoul(fields[2], NULL, 10);
		else if (!group[strspn(group, "0123456789")])
			user->gid = strtoul(group, NULL, 10);
		else
			return AT_GROUP;
	}
	user->groups[0] = user->gid;
	return 0;
}

static void child(int first, const struct run *run, const int fds[3], char **words)
{
	char **arguments = words + 2, **environment = arguments + run->arguments + 1;
	static struct user user;
	struct program *program;
	sigset_t none;
	int i;

	sigemptyset(&none);
	sigprocmask(SIG_SETMASK, &none, NULL);
	signal(SIGPIPE, SIG_DFL);
	setsid();
	/* /proc shows the namespace of who mounts it. */
	if (first) {
		mount("proc", "/proc", "proc", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
		/* docker run -w makes the directory. */
		make_directories(words[0]);
	}
	errno = 0;
	i = find_user(words[1], &user);
	if (i)
		fail(i);
	for (i = 0; environment[i] && strncmp(environment[i], "HOME=", 5); i++)
		;
	/* There is room for it. */
	if (!environment[i])
		environment[i] = user.home;
	if (run->terminal) {
		ioctl(fds[0], TIOCSCTTY, 0);
		if (fchown(fds[0], user.uid, -1))
			fail(AT_MEMORY);
	}
	for (i = 0; i < 3; i++)
		dup2(fds[i], i);
	if (run->task) {
		/* Nothing is executed that would close them. */
		for (program = programs; program; program = program->next) {
			close(program->input);
			close(program->output);
			close(program->error);
			close(program->starting);
		}
		for (i = 0; i < 3; i++)
			close(fds[i]);
		close(starting);
		_exit(run_task(run->task, arguments));
	}
	if (chdir(words[0]))
		fail(AT_DIRECTORY);
	if (setgroups(user.count, user.groups) || setgid(user.gid) || setuid(user.uid))
		fail(AT_MEMORY);
	execute(arguments, environment);
}

static int open_terminal(const struct run *run, int *other)
{
	struct winsize size = { .ws_row = run->rows, .ws_col = run->columns };
	int fd, unlocked = 0;

	fd = open("/dev/pts/ptmx", O_RDWR | O_NOCTTY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	ioctl(fd, TIOCSWINSZ, &size);
	if (ioctl(fd, TIOCSPTLCK, &unlocked) ||
	    (*other = ioctl(fd, TIOCGPTPEER, O_RDWR | O_NOCTTY | O_CLOEXEC)) < 0) {
		close(fd);
		return -1;
	}
	return fd;
}

/* The ends of the program in theirs, ours in the program. */
static int open_ends(struct program *program, const struct run *run, int theirs[3])
{
	int ends[2];

	if (run->terminal) {
		program->output = open_terminal(run, &theirs[0]);
		if (program->output < 0)
			return -1;
		theirs[1] = theirs[2] = theirs[0];
		if (run->input)
			program->input = program->output;
		return 0;
	}
	if (run->input) {
		if (pipe2(ends, O_CLOEXEC))
			return -1;
		theirs[0] = ends[0];
		program->input = ends[1];
	} else {
		theirs[0] = open("/dev/null", O_RDONLY | O_CLOEXEC);
		if (theirs[0] < 0)
			return -1;
	}
	if (pipe2(ends, O_CLOEXEC))
		return -1;
	program->output = ends[0];
	theirs[1] = ends[1];
	if (pipe2(ends, O_CLOEXEC))
		return -1;
	program->error = ends[0];
	theirs[2] = ends[1];
	return 0;
}

/* The program could not be started. When it was the command, that is the end. */
static void fail_program(struct program *program, enum step step, int reason)
{
	int first = program == command;

	send_failure(program->number, step, reason);
	if (first)
		_exit(reason == ENOENT ? 127 : 126);
	forget(program);
}

static void run_program(unsigned int number, uint8_t *data, unsigned int size)
{
	static char *words[4096];
	struct program *program;
	struct run run;
	int theirs[3] = { -1, -1, -1 }, ends[2] = { -1, -1 };
	unsigned int count = 0, at = sizeof(run), i;
	int first, reason = 0;

	memcpy(&run, data, sizeof(run));
	first = !command && !run.task;
	program = new_program(number);
	if (!program) {
		send_failure(number, AT_MEMORY, ENOMEM);
		if (first)
			_exit(126);
		return;
	}
	program->terminal = run.terminal;
	if (first)
		command = program;

	/* The directory, the user, the arguments, a null, the environment, room
	 * for one more, a null. */
	while (at < size && count < sizeof(words) / sizeof(*words) - 3) {
		if (count == 2u + run.arguments)
			words[count++] = NULL;
		words[count++] = (char *)data + at;
		at += strlen((char *)data + at) + 1;
	}
	if (count == 2u + run.arguments)
		words[count++] = NULL;
	words[count] = words[count + 1] = NULL;

	if (at < size) {
		reason = E2BIG;
	} else if (open_ends(program, &run, theirs) || pipe2(ends, O_CLOEXEC)) {
		reason = errno;
	} else {
		program->starting = ends[0];
		if (program->input >= 0)
			fcntl(program->input, F_SETFL, O_NONBLOCK);
		if (first)
			unshare(CLONE_NEWPID);
		program->pid = fork();
		if (!program->pid) {
			starting = ends[1];
			child(first, &run, theirs, words);
		}
		if (program->pid < 0)
			reason = errno;
	}
	for (i = 0; i < 3; i++)
		if (theirs[i] >= 0 && (!i || theirs[i] != theirs[0]))
			close(theirs[i]);
	if (ends[1] >= 0)
		close(ends[1]);
	if (reason)
		fail_program(program, AT_MEMORY, reason);
}

/* The child has executed the program, or says why not. Answers whether the
 * program is still there. */
static int hear_start(struct program *program)
{
	uint8_t why[2];
	ssize_t count;

	do
		count = read(program->starting, why, sizeof(why));
	while (count < 0 && errno == EINTR);
	close_end(&program->starting);
	if (count == sizeof(why)) {
		if (!program->ended)
			waitpid(program->pid, NULL, 0);
		fail_program(program, why[0], why[1]);
		return 0;
	}
	send_frame('S', program->number, NULL, 0);
	return 1;
}

static void listen_at(unsigned int number, char *path)
{
	struct sockaddr_un address = { .sun_family = AF_UNIX };
	struct program *program = new_program(number);

	if (!program || strlen(path) >= sizeof(address.sun_path)) {
		send_failure(number, AT_MEMORY, ENOMEM);
		return;
	}
	strcpy(address.sun_path, path);
	make_parents(path);
	unlink(path);
	program->listens = 1;
	program->output = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
	if (program->output < 0 || bind(program->output, (struct sockaddr *)&address, sizeof(address)) ||
	    listen(program->output, 64)) {
		send_failure(number, AT_MEMORY, errno);
		forget(program);
		return;
	}
	chmod(path, 0660);
	send_frame('S', number, NULL, 0);
}

static void connected(struct program *listener)
{
	static unsigned int last;
	struct program *program;
	uint8_t data[2] = { listener->number, listener->number >> 8 };
	int fd = accept4(listener->output, NULL, NULL, SOCK_CLOEXEC | SOCK_NONBLOCK);

	if (fd < 0)
		return;
	do
		last = (last + 1) & 0x7fff;
	while (program_numbered(0x8000 | last));
	program = new_program(0x8000 | last);
	if (!program) {
		close(fd);
		return;
	}
	program->connection = 1;
	program->output = fd;
	program->input = fcntl(fd, F_DUPFD_CLOEXEC, 3);
	send_frame('N', program->number, data, sizeof(data));
}

static void take_input(struct program *program, const uint8_t *data, unsigned int size)
{
	if (!size) {
		program->input_ended = 1;
		return;
	}
	if (program->from) {
		memmove(program->pending, program->pending + program->from, program->to - program->from);
		program->to -= program->from;
		program->from = 0;
	}
	if (size > INPUT_ROOM - program->to)
		size = INPUT_ROOM - program->to;
	memcpy(program->pending + program->to, data, size);
	program->to += size;
}

static void take_frame(int kind, unsigned int number, uint8_t *data, unsigned int size)
{
	struct program *program;

	if (kind == 'R') {
		if (size >= sizeof(struct run))
			run_program(number, data, size);
		return;
	}
	if (kind == 'L') {
		listen_at(number, (char *)data);
		return;
	}
	/* It may have ended while this was on its way. */
	program = program_numbered(number);
	if (!program)
		return;
	if (kind == 'I') {
		take_input(program, data, size);
	} else if (kind == 'W' && size == 4) {
		struct winsize window = {
			.ws_row = data[0] | data[1] << 8,
			.ws_col = data[2] | data[3] << 8,
		};

		if (program->terminal)
			ioctl(program->output, TIOCSWINSZ, &window);
	} else if (kind == 'K' && size == 1 && !program->ended) {
		kill(program->pid, data[0]);
	}
}

static void read_console(void)
{
	static uint8_t *buffer;
	static size_t room, there;
	size_t at = 0, size;
	ssize_t count;

	if (room - there < 4096) {
		room += 16384;
		buffer = realloc(buffer, room);
		if (!buffer)
			_exit(255);
	}
	count = read(CONSOLE, buffer + there, room - there - 1);
	if (count <= 0) {
		if (count < 0 && errno == EINTR)
			return;
		_exit(255);
	}
	there += count;
	while (there - at >= HEADER) {
		uint8_t *frame = buffer + at, after;

		if (frame[0] != MARK) {
			at++;
			continue;
		}
		size = frame[4] | frame[5] << 8 | (size_t)frame[6] << 16 | (size_t)frame[7] << 24;
		if (there - at - HEADER < size)
			break;
		/* A string at its end ends there. */
		after = frame[HEADER + size];
		frame[HEADER + size] = 0;
		take_frame(frame[1], frame[2] | frame[3] << 8, frame + HEADER, size);
		frame[HEADER + size] = after;
		at += HEADER + size;
	}
	memmove(buffer, buffer + at, there - at);
	there -= at;
}

/* Hand pending input on. What a program that closed its input does not read
 * counts as taken. */
static void pass_input(struct program *program)
{
	ssize_t count = program->to - program->from;
	uint32_t taken;

	if (!count)
		return;
	if (program->input >= 0) {
		count = write(program->input, program->pending + program->from, count);
		if (count < 0) {
			if (errno == EAGAIN || errno == EINTR)
				return;
			close_input(program);
			count = program->to - program->from;
		}
	}
	program->from += count;
	taken = count;
	send_frame('A', program->number, &taken, sizeof(taken));
}

/* One piece of what the program wrote. Answers whether there was one. */
static int pass_output(struct program *program, int kind, int *fd)
{
	uint8_t data[OUTPUT_PIECE];
	ssize_t count;

	if (*fd < 0)
		return 0;
	count = read(*fd, data, sizeof(data));
	if (count < 0 && (errno == EINTR || errno == EAGAIN))
		return 0;
	if (count <= 0) {
		/* A terminal that nobody has open any more is an error. */
		if (fd == &program->output && program->input == *fd)
			program->input = -1;
		close_end(fd);
		if (program->connection)
			send_frame('Z', program->number, NULL, 0);
		return 0;
	}
	send_frame(kind, program->number, data, count);
	return 1;
}

static int readable(int fd)
{
	struct pollfd each = { .fd = fd, .events = POLLIN };

	return fd >= 0 && poll(&each, 1, 0) > 0;
}

/* A program has ended: send the rest of what it wrote and its status. What
 * it left in the background may still have its output open; of the command
 * nothing is left. */
static void finish(struct program *program)
{
	uint8_t status = WIFSIGNALED(program->status) ? 128 + WTERMSIG(program->status) : WEXITSTATUS(program->status);

	if (program->starting >= 0 && !hear_start(program))
		return;
	while (readable(program->output) && pass_output(program, 'O', &program->output))
		;
	while (readable(program->error) && pass_output(program, 'E', &program->error))
		;
	send_frame('X', program->number, &status, 1);
	if (program == command)
		_exit(status);
	forget(program);
}

static void reap(void)
{
	struct program *program, *next;
	int status;
	pid_t pid;

	while ((pid = waitpid(-1, &status, WNOHANG)) > 0)
		for (program = programs; program; program = program->next)
			if (program->pid == pid) {
				program->ended = 1;
				program->status = status;
			}
	/* The command last: with it the machine ends. */
	for (program = programs; program; program = next) {
		next = program->next;
		if (program->ended && program != command)
			finish(program);
	}
	for (program = programs; program; program = next) {
		next = program->next;
		if (program->connection && program->input < 0 && program->output < 0) {
			uint8_t none = 0;

			send_frame('X', program->number, &none, 1);
			forget(program);
		}
	}
	if (command && command->ended)
		finish(command);
}

static void child_ended(int signal)
{
	(void)signal;
}

static int wait_for(int fd, short events, struct pollfd *polled, int *count)
{
	if (fd < 0 || *count >= 3 * PROGRAMS)
		return -1;
	polled[*count] = (struct pollfd){ .fd = fd, .events = events };
	return (*count)++;
}

int main(void)
{
	static struct pollfd polled[3 * PROGRAMS];
	struct sigaction action = { .sa_handler = child_ended };
	sigset_t blocked, open;
	struct termios console;
	struct program *program, *next;
	int count;

	/* The image and the kernel have them in memory. */
	unlink("/.hypervisor-init");
	mkdir("/dev/pts", 0755);
	mount("devpts", "/dev/pts", "devpts", MS_NOSUID | MS_NOEXEC, "mode=620,ptmxmode=666");

	tcgetattr(CONSOLE, &console);
	cfmakeraw(&console);
	tcsetattr(CONSOLE, TCSANOW, &console);

	sigemptyset(&blocked);
	sigaddset(&blocked, SIGCHLD);
	sigprocmask(SIG_BLOCK, &blocked, &open);
	sigaction(SIGCHLD, &action, NULL);
	signal(SIGPIPE, SIG_IGN);
	send_frame('H', 0, NULL, 0);

	for (;;) {
		count = 0;
		wait_for(CONSOLE, POLLIN, polled, &count);
		for (program = programs; program; program = program->next) {
			if (program->from == program->to && program->input_ended && !program->terminal)
				close_input(program);
			if (program->input < 0)
				pass_input(program);
			if (program->from < program->to)
				wait_for(program->input, POLLOUT, polled, &count);
			wait_for(program->starting, POLLIN, polled, &count);
			wait_for(program->output, POLLIN, polled, &count);
			wait_for(program->error, POLLIN, polled, &count);
		}
		if (ppoll(polled, count, NULL, &open) > 0) {
			for (program = programs; program; program = next) {
				next = program->next;
				if (readable(program->starting) && !hear_start(program))
					continue;
				pass_input(program);
				if (program->listens && readable(program->output))
					connected(program);
				else if (readable(program->output))
					pass_output(program, 'O', &program->output);
				if (readable(program->error))
					pass_output(program, 'E', &program->error);
			}
			if (polled[0].revents)
				read_console();
		}
		reap();
	}
}
