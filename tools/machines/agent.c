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
 *     R  run: struct run, then the working directory, the arguments and
 *        the environment, each ending in a zero byte
 *     I  input for the program; with a length of 0, the end of its input
 *     W  the size of its terminal: rows and columns, 16 bits each
 *     K  a signal for it: one byte
 *   from the agent
 *     H  the agent is there
 *     O  the program wrote this to its standard output, or its terminal
 *     E  the program wrote this to its standard error
 *     A  so many bytes of its input have been taken (32 bits). The other
 *        end never has more than INPUT_ROOM bytes under way
 *     X  the program has ended: its exit status, one byte, or 128 plus the
 *        number of the signal. Everything it wrote has been sent before
 *     F  the program could not be started: at what (a letter of enum step)
 *        and why (errno), a byte each
 *
 * The first program is the command of the guest. It is process 1 of a PID
 * namespace, in which all the others run too, as in a container: it gets
 * only the signals that it handles, and when it ends, so does everything.
 * The agent ends with its status, and with the agent the machine.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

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
	uint16_t rows;
	uint16_t columns;
	uint16_t arguments;
};

enum step {
	AT_MEMORY = 'm',	/* no room, or no terminal or pipe left */
	AT_DIRECTORY = 'd',
	AT_EXECUTION = 'x',
	AT_A_DIRECTORY = 'i',	/* what should be executed is one */
};

struct program {
	struct program *next;
	unsigned int number;
	pid_t pid;
	int terminal;		/* whether the three are one terminal */
	int input;		/* -1 when closed; so are the others */
	int output;
	int error;
	int input_ended;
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
	free(program);
}

static struct program *program_numbered(unsigned int number)
{
	struct program *program = programs;

	while (program && program->number != number)
		program = program->next;
	return program;
}

/* What the child of vfork() tells its parent, whose memory it uses. */
static volatile int failed_step, failed_reason;

static void fail(enum step step)
{
	failed_reason = errno;
	failed_step = step;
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

static void make_directories(char *path)
{
	char *slash = path;

	while (*slash && (slash = strchr(slash + 1, '/'))) {
		*slash = 0;
		mkdir(path, 0755);
		*slash = '/';
	}
	mkdir(path, 0755);
}

static void child(int first, int terminal, const int fds[3], char *directory, char **arguments,
		  char **environment)
{
	sigset_t none;
	int i;

	sigemptyset(&none);
	sigprocmask(SIG_SETMASK, &none, NULL);
	setsid();
	/* /proc shows the namespace of who mounts it. */
	if (first) {
		mount("proc", "/proc", "proc", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
		/* docker run -w makes the directory. */
		make_directories(directory);
	}
	if (terminal)
		ioctl(fds[0], TIOCSCTTY, 0);
	for (i = 0; i < 3; i++)
		dup2(fds[i], i);
	if (chdir(directory))
		fail(AT_DIRECTORY);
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

static void run_program(unsigned int number, uint8_t *data, unsigned int size)
{
	static char *words[4096];
	struct program *program;
	struct run run;
	int theirs[3] = { -1, -1, -1 };
	unsigned int count = 0, at = sizeof(run), i;
	char **environment;
	int first = !command;

	memcpy(&run, data, sizeof(run));
	program = calloc(1, sizeof(*program));
	if (!program) {
		send_failure(number, AT_MEMORY, ENOMEM);
		if (first)
			_exit(126);
		return;
	}
	program->number = number;
	program->terminal = run.terminal;
	program->input = program->output = program->error = -1;
	program->next = programs;
	programs = program;

	/* The directory, the arguments, a null, the environment, a null. */
	failed_step = 0;
	while (at < size && count < sizeof(words) / sizeof(*words) - 2) {
		if (count == 1u + run.arguments)
			words[count++] = NULL;
		words[count++] = (char *)data + at;
		at += strlen((char *)data + at) + 1;
	}
	if (count == 1u + run.arguments)
		words[count++] = NULL;
	words[count] = NULL;
	environment = words + run.arguments + 2;

	if (at < size) {
		failed_step = AT_MEMORY;
		failed_reason = E2BIG;
	} else if (open_ends(program, &run, theirs)) {
		failed_step = AT_MEMORY;
		failed_reason = errno;
	} else {
		if (program->input >= 0)
			fcntl(program->input, F_SETFL, O_NONBLOCK);
		program->pid = vfork();
		if (!program->pid)
			child(first, run.terminal, theirs, words[0], words + 1, environment);
		if (program->pid < 0) {
			failed_step = AT_MEMORY;
			failed_reason = errno;
		}
	}
	for (i = 0; i < 3; i++)
		if (theirs[i] >= 0 && (!i || theirs[i] != theirs[0]))
			close(theirs[i]);
	if (failed_step) {
		if (program->pid > 0)
			waitpid(program->pid, NULL, 0);
		send_failure(number, failed_step, failed_reason);
		forget(program);
		if (first)
			_exit(failed_reason == ENOENT ? 127 : 126);
		return;
	}
	if (first)
		command = program;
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
	struct program *program;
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
	unshare(CLONE_NEWPID);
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
			wait_for(program->output, POLLIN, polled, &count);
			wait_for(program->error, POLLIN, polled, &count);
		}
		if (ppoll(polled, count, NULL, &open) > 0) {
			for (program = programs; program; program = program->next) {
				pass_input(program);
				if (readable(program->output))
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
