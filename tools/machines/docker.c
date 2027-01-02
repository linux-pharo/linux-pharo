// SPDX-License-Identifier: GPL-2.0
/*
 * A small docker command for the Linux in the image, which cannot run the
 * real one: that is written in Go, and programs here are made from LLVM
 * bitcode. It knows
 *
 *   run [-d] [-i] [-t] [--rm] [--name N] [-e V] [-p P] [-v V] [-w D] [-u U]
 *       [-m BYTES] [--device D] [--privileged] IMAGE [COMMAND...]
 *   exec [-d] [-i] [-t] [-e V] [-w D] [-u U] CONTAINER COMMAND...
 *   start [-a] [-i], stop [-t SECONDS], restart [-t SECONDS], kill, rm [-f]
 *   ps [-a] [-q] [-l] [-n N] [-f FILTER] [--no-trunc]
 *   logs [-f] [-n LINES], images [-q], version, info
 *
 * and prints what the real one prints. It speaks the API of the Docker
 * Engine over the Unix socket of DOCKER_HOST (default: /var/run/docker.sock,
 * which docker run -v shows to a container).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#define API "/v1.47"

/* Text that grows. */
struct text {
	char *at;
	size_t size, room;
};

static void *allocate(void *old, size_t size)
{
	void *new = realloc(old, size);

	if (!new) {
		fprintf(stderr, "docker: out of memory\n");
		exit(1);
	}
	return new;
}

static void add_bytes(struct text *text, const void *bytes, size_t size)
{
	if (text->size + size + 1 > text->room) {
		text->room = (text->size + size + 1) * 2;
		text->at = allocate(text->at, text->room);
	}
	memcpy(text->at + text->size, bytes, size);
	text->size += size;
	text->at[text->size] = 0;
}

static void add(struct text *text, const char *string)
{
	add_bytes(text, string, strlen(string));
}

static void add_format(struct text *text, const char *format, ...)
{
	char line[1024];
	va_list arguments;

	va_start(arguments, format);
	vsnprintf(line, sizeof(line), format, arguments);
	va_end(arguments);
	add(text, line);
}

/* As a string of JSON. */
static void add_quoted(struct text *text, const char *string)
{
	add(text, "\"");
	for (; *string; string++) {
		unsigned char c = *string;

		if (c == '"' || c == '\\')
			add_format(text, "\\%c", c);
		else if (c < ' ')
			add_format(text, "\\u%04x", c);
		else
			add_bytes(text, string, 1);
	}
	add(text, "\"");
}

static void add_list(struct text *text, const char *name, char **strings, int count)
{
	int i;

	add_format(text, ",\"%s\":[", name);
	for (i = 0; i < count; i++) {
		if (i)
			add(text, ",");
		add_quoted(text, strings[i]);
	}
	add(text, "]");
}

/* In a URL. */
static void add_escaped(struct text *text, const char *string)
{
	for (; *string; string++)
		if (strchr("-_.~", *string) || (*string >= '0' && *string <= '9') ||
		    (*string >= 'a' && *string <= 'z') || (*string >= 'A' && *string <= 'Z'))
			add_bytes(text, string, 1);
		else
			add_format(text, "%%%02X", (unsigned char)*string);
}

/* What was read of JSON. */
struct json {
	char kind;		/* { [ " or 0 for numbers, true, false and null */
	char *name;		/* in an object */
	char *value;		/* of a string and of the last kind */
	struct json *first, *next;
};

static char *read_string(const char **from)
{
	const char *at = *from + 1;
	struct text text = { 0 };
	unsigned int code;
	char bytes[4];

	add(&text, "");
	while (*at && *at != '"') {
		if (*at != '\\') {
			add_bytes(&text, at++, 1);
			continue;
		}
		at++;
		if (*at == 'u' && sscanf(at + 1, "%4x", &code) == 1) {
			at += 5;
			if (code < 0x80) {
				bytes[0] = code;
				add_bytes(&text, bytes, 1);
			} else if (code < 0x800) {
				bytes[0] = 0xc0 | code >> 6;
				bytes[1] = 0x80 | (code & 63);
				add_bytes(&text, bytes, 2);
			} else {
				bytes[0] = 0xe0 | code >> 12;
				bytes[1] = 0x80 | (code >> 6 & 63);
				bytes[2] = 0x80 | (code & 63);
				add_bytes(&text, bytes, 3);
			}
			continue;
		}
		if (!*at)
			break;
		bytes[0] = *at == 'n' ? '\n' : *at == 't' ? '\t' : *at == 'r' ? '\r' : *at == 'b' ? '\b' : *at == 'f' ? '\f' : *at;
		add_bytes(&text, bytes, 1);
		at++;
	}
	*from = *at ? at + 1 : at;
	return text.at;
}

static struct json *read_json(const char **from)
{
	struct json *json = calloc(1, sizeof(*json)), **last;
	const char *at;

	if (!json)
		exit(1);
	*from += strspn(*from, " \t\r\n");
	if (**from == '"') {
		json->kind = '"';
		json->value = read_string(from);
		return json;
	}
	if (**from == '{' || **from == '[') {
		char *name = NULL;

		json->kind = **from;
		last = &json->first;
		++*from;
		for (;;) {
			*from += strspn(*from, " \t\r\n,");
			if (!**from)
				return json;
			if (**from == '}' || **from == ']') {
				++*from;
				return json;
			}
			if (json->kind == '{') {
				if (**from != '"')
					return json;
				name = read_string(from);
				*from += strspn(*from, " \t\r\n:");
			}
			*last = read_json(from);
			(*last)->name = name;
			last = &(*last)->next;
		}
	}
	at = *from;
	*from += strcspn(*from, ",]} \t\r\n");
	/* Something that is none of these must not stop here for ever. */
	if (*from == at && **from)
		++*from;
	json->value = strndup(at, *from - at);
	return json;
}

static struct json *parse(const char *text)
{
	return read_json(&text);
}

static struct json *field(struct json *json, const char *name)
{
	struct json *each;

	if (!json)
		return NULL;
	for (each = json->first; each; each = each->next)
		if (each->name && !strcmp(each->name, name))
			return each;
	return NULL;
}

static const char *string_in(struct json *json, const char *name)
{
	struct json *found = field(json, name);

	return found && found->value && strcmp(found->value, "null") ? found->value : "";
}

static long long number_in(struct json *json, const char *name)
{
	return atoll(string_in(json, name));
}

/* HTTP, a connection for each request. */
struct answer {
	int fd;
	int status;
	struct text body;	/* what has been read of it */
	long length;		/* -1: to the end */
	int chunked;
};

static int connected(void)
{
	struct sockaddr_un address = { .sun_family = AF_UNIX };
	const char *host = getenv("DOCKER_HOST");
	int fd;

	if (!host || !*host)
		host = "unix:///var/run/docker.sock";
	if (strncmp(host, "unix://", 7)) {
		fprintf(stderr, "docker: DOCKER_HOST has to begin with unix:// here: %s\n", host);
		exit(1);
	}
	strncpy(address.sun_path, host + 7, sizeof(address.sun_path) - 1);
	fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	if (fd < 0 || connect(fd, (struct sockaddr *)&address, sizeof(address))) {
		if (errno == EACCES)
			fprintf(stderr, "permission denied while trying to connect to the docker API at %s\n", host);
		else
			fprintf(stderr, "Cannot connect to the Docker daemon at %s. Is the docker daemon running?\n", host);
		exit(1);
	}
	return fd;
}

static int write_all(int fd, const char *data, size_t size)
{
	ssize_t count;

	while (size) {
		count = write(fd, data, size);
		if (count < 0 && errno == EINTR)
			continue;
		if (count <= 0)
			return -1;
		data += count;
		size -= count;
	}
	return 0;
}

/* Send it and read the head of the answer. */
static struct answer ask(const char *method, const char *path, const char *body, int upgrade)
{
	struct answer answer = { .length = -1 };
	struct text head = { 0 };
	char piece[4096], *end, *line;
	ssize_t count;

	answer.fd = connected();
	add_format(&head, "%s " API, method);
	add(&head, path);
	add(&head, " HTTP/1.1\r\nHost: docker\r\nUser-Agent: Docker-Client/linux-pharo (linux)\r\n");
	if (upgrade)
		add(&head, "Connection: Upgrade\r\nUpgrade: tcp\r\n");
	else
		add(&head, "Connection: close\r\n");
	if (body)
		add(&head, "Content-Type: application/json\r\n");
	if (body || strcmp(method, "GET"))
		add_format(&head, "Content-Length: %u\r\n", body ? (unsigned int)strlen(body) : 0);
	add(&head, "\r\n");
	if (body)
		add(&head, body);
	write_all(answer.fd, head.at, head.size);
	head.size = 0;
	*head.at = 0;
	while (!(end = strstr(head.at, "\r\n\r\n"))) {
		count = read(answer.fd, piece, sizeof(piece));
		if (count < 0 && errno == EINTR)
			continue;
		if (count <= 0) {
			fprintf(stderr, "error during connect: the server closed the connection\n");
			exit(1);
		}
		add_bytes(&head, piece, count);
	}
	sscanf(head.at, "HTTP/%*s %d", &answer.status);
	add_bytes(&answer.body, end + 4, head.at + head.size - (end + 4));
	*end = 0;
	line = strcasestr(head.at, "\r\nContent-Length:");
	if (line)
		answer.length = atol(line + 17);
	answer.chunked = !!strcasestr(head.at, "\r\nTransfer-Encoding: chunked");
	if (answer.status == 204 || answer.status == 304)
		answer.length = 0;
	free(head.at);
	return answer;
}

static void read_body(struct answer *answer)
{
	char piece[4096];
	ssize_t count;

	while (answer->length < 0 || answer->body.size < (size_t)answer->length) {
		count = read(answer->fd, piece, sizeof(piece));
		if (count < 0 && errno == EINTR)
			continue;
		if (count <= 0)
			break;
		add_bytes(&answer->body, piece, count);
	}
	close(answer->fd);
	if (answer->chunked) {
		char *from = answer->body.at, *to = from, *end = from + answer->body.size;
		unsigned long size;

		/* A size in hexadecimal, so many bytes, and so on until it is 0. */
		while (from < end && (size = strtoul(from, &from, 16)) && (from = strstr(from, "\r\n"))) {
			from += 2;
			if (size > (unsigned long)(end - from))
				size = end - from;
			memmove(to, from, size);
			to += size;
			from += size + 2;
		}
		*to = 0;
		answer->body.size = to - answer->body.at;
	}
}

/* All of it. */
static struct answer request(const char *method, const char *path, const char *body)
{
	struct answer answer = ask(method, path, body, 0);

	read_body(&answer);
	return answer;
}

static const char *message_of(struct answer *answer)
{
	return string_in(parse(answer->body.at), "message");
}

/* Says what went wrong, if it did. */
static int failed(struct answer *answer)
{
	if (answer->status < 400)
		return 0;
	fprintf(stderr, "Error response from daemon: %s\n", message_of(answer));
	return 1;
}

static struct termios before;
static int raw;

static void cook(void)
{
	if (raw)
		tcsetattr(0, TCSAFLUSH, &before);
	raw = 0;
}

static volatile sig_atomic_t resized;

static void window_changed(int signal)
{
	(void)signal;
	resized = 1;
}

/* Tell the server the size of this terminal. */
static void send_size(const char *resource)
{
	struct winsize size;
	struct text path = { 0 };

	if (ioctl(0, TIOCGWINSZ, &size) || !size.ws_row)
		return;
	add_format(&path, "/%s/resize?h=%d&w=%d", resource, size.ws_row, size.ws_col);
	request("POST", path.at, NULL);
	free(path.at);
}

/* The frames of a stream without a terminal: which output, and how long. */
static void pass_frames(struct text *unread)
{
	size_t at = 0, size;
	uint8_t *frame;

	while (unread->size - at >= 8) {
		frame = (uint8_t *)unread->at + at;
		size = (size_t)frame[4] << 24 | frame[5] << 16 | frame[6] << 8 | frame[7];
		if (unread->size - at - 8 < size)
			break;
		write_all(frame[0] == 2 ? 2 : 1, (char *)frame + 8, size);
		at += 8 + size;
	}
	memmove(unread->at, unread->at + at, unread->size - at);
	unread->size -= at;
}

/* Carry what is typed and shown until the other side has ended. resource is
 * what has a size, when terminal. */
static void carry(struct answer *stream, int input, int terminal, const char *resource)
{
	struct text unread = stream->body;
	struct pollfd polled[2];
	char piece[8192];
	ssize_t count;

	if (terminal && isatty(0)) {
		struct sigaction action = { .sa_handler = window_changed };
		struct termios mode;

		sigaction(SIGWINCH, &action, NULL);
		if (input && !tcgetattr(0, &before)) {
			mode = before;
			cfmakeraw(&mode);
			raw = 1;
			atexit(cook);
			tcsetattr(0, TCSANOW, &mode);
		}
	}
	if (!input && !terminal)
		shutdown(stream->fd, SHUT_WR);
	for (;;) {
		if (terminal) {
			write_all(1, unread.at, unread.size);
			unread.size = 0;
		} else {
			pass_frames(&unread);
		}
		if (resized) {
			resized = 0;
			send_size(resource);
		}
		polled[0] = (struct pollfd){ .fd = stream->fd, .events = POLLIN };
		polled[1] = (struct pollfd){ .fd = input ? 0 : -1, .events = POLLIN };
		if (poll(polled, 2, -1) < 0)
			continue;
		if (polled[1].revents) {
			count = read(0, piece, sizeof(piece));
			if (count > 0) {
				write_all(stream->fd, piece, count);
			} else {
				input = 0;
				shutdown(stream->fd, SHUT_WR);
			}
		}
		if (polled[0].revents) {
			count = read(stream->fd, piece, sizeof(piece));
			if (count <= 0)
				break;
			add_bytes(&unread, piece, count);
		}
	}
	close(stream->fd);
	cook();
}

/* Options that run and exec have in common. */
struct options {
	int detach, input, terminal, remove;
	const char *name, *directory, *user, *memory, *entrypoint, *hostname;
	char *environment[256], *ports[64], *volumes[64], *devices[16];
	int environment_count, port_count, volume_count, device_count;
};

static void usage(const char *text)
{
	fprintf(stderr, "%s\n", text);
	exit(1);
}

/* Reads the options before the first other word, and answers where that is. */
static int read_options(struct options *options, int count, char **words, const char *command)
{
	int i;

	for (i = 0; i < count && words[i][0] == '-' && words[i][1]; i++) {
		char *word = words[i], *value = NULL, *letter;
		char name[40];
		size_t length;

		if (word[1] != '-') {
			/* -itd, and at the end perhaps one with a value: -eA=1 */
			for (letter = word + 1; *letter && strchr("dit", *letter); letter++) {
				options->detach |= *letter == 'd';
				options->input |= *letter == 'i';
				options->terminal |= *letter == 't';
			}
			if (!*letter)
				continue;
			name[0] = *letter;
			name[1] = 0;
			value = letter[1] ? letter + 1 : NULL;
		} else {
			if (!strcmp(word, "--"))
				return i + 1;
			length = strcspn(word + 2, "=");
			if (length >= sizeof(name))
				length = sizeof(name) - 1;
			memcpy(name, word + 2, length);
			name[length] = 0;
			if (word[2 + length] == '=')
				value = word + 3 + length;
			if (!strcmp(name, "rm")) {
				options->remove = 1;
				continue;
			}
			if (!strcmp(name, "detach") || !strcmp(name, "interactive") || !strcmp(name, "tty")) {
				options->detach |= *name == 'd';
				options->input |= *name == 'i';
				options->terminal |= *name == 't';
				continue;
			}
			if (!strcmp(name, "privileged") || !strcmp(name, "init"))
				continue;
		}
		if (!value) {
			if (++i == count) {
				fprintf(stderr, "flag needs an argument: %s\n", word);
				exit(125);
			}
			value = words[i];
		}
#define MORE(list, number) \
		do { \
			if (options->number < (int)(sizeof(options->list) / sizeof(*options->list))) \
				options->list[options->number++] = value; \
		} while (0)
		if (!strcmp(name, "name"))
			options->name = value;
		else if (!strcmp(name, "e") || !strcmp(name, "env"))
			MORE(environment, environment_count);
		else if (!strcmp(name, "p") || !strcmp(name, "publish"))
			MORE(ports, port_count);
		else if (!strcmp(name, "v") || !strcmp(name, "volume"))
			MORE(volumes, volume_count);
		else if (!strcmp(name, "device"))
			MORE(devices, device_count);
		else if (!strcmp(name, "w") || !strcmp(name, "workdir"))
			options->directory = value;
		else if (!strcmp(name, "u") || !strcmp(name, "user"))
			options->user = value;
		else if (!strcmp(name, "m") || !strcmp(name, "memory"))
			options->memory = value;
		else if (!strcmp(name, "entrypoint"))
			options->entrypoint = value;
		else if (!strcmp(name, "h") || !strcmp(name, "hostname"))
			options->hostname = value;
		else {
			fprintf(stderr, "unknown flag: %s\n\nRun 'docker %s --help' for more information\n", word, command);
			exit(125);
		}
#undef MORE
	}
	return i;
}

/* -e NAME takes the value that it has here. */
static void find_values(struct options *options)
{
	int i, kept = 0;

	for (i = 0; i < options->environment_count; i++) {
		char *each = options->environment[i], *value, *whole;

		if (!strchr(each, '=')) {
			value = getenv(each);
			if (!value)
				continue;
			whole = allocate(NULL, strlen(each) + strlen(value) + 2);
			sprintf(whole, "%s=%s", each, value);
			each = whole;
		}
		options->environment[kept++] = each;
	}
	options->environment_count = kept;
}

static long long bytes_in(const char *text)
{
	char *end;
	long long number = strtoll(text, &end, 10);

	switch (*end | 32) {
	case 'g':
		number *= 1024;
		/* fall through */
	case 'm':
		number *= 1024;
		/* fall through */
	case 'k':
		number *= 1024;
	}
	return number;
}

/* [ADDRESS:][HOST:]PORT[/tcp] */
static void add_ports(struct text *body, struct options *options)
{
	int i;

	add(body, ",\"PortBindings\":{");
	for (i = 0; i < options->port_count; i++) {
		char *whole = strdup(options->ports[i]), *protocol = strchr(whole, '/');
		char *port = strrchr(whole, ':'), *host, *address = "";

		if (protocol)
			*protocol++ = 0;
		host = "";
		if (port) {
			*port++ = 0;
			host = strrchr(whole, ':');
			if (host) {
				*host++ = 0;
				address = whole;
			} else {
				host = whole;
			}
		} else {
			port = whole;
		}
		add_format(body, "%s\"%s/%s\":[{\"HostIp\":\"%s\",\"HostPort\":\"%s\"}]", i ? "," : "", port,
			   protocol ? protocol : "tcp", address, host);
	}
	add(body, "}");
}

static void add_size(struct text *body)
{
	struct winsize size;

	if (!ioctl(0, TIOCGWINSZ, &size) && size.ws_row)
		add_format(body, ",\"ConsoleSize\":[%d,%d]", size.ws_row, size.ws_col);
}

/* The exit status that the docker command gives to what could not run. */
static int start_failure(const char *message)
{
	fprintf(stderr, "docker: Error response from daemon: %s\n\nRun 'docker run --help' for more information\n", message);
	if (strstr(message, "executable file not found") || strstr(message, "no such file or directory"))
		return 127;
	return strstr(message, "permission denied") ? 126 : 125;
}

static void need_terminal(struct options *options)
{
	if (options->input && options->terminal && !options->detach && !isatty(0)) {
		fprintf(stderr, "the input device is not a TTY\n");
		exit(1);
	}
}

static int run(int count, char **words)
{
	struct options options = { 0 };
	struct text body = { 0 }, path = { 0 };
	struct answer answer, stream = { 0 }, end;
	struct json *json, *each;
	const char *image;
	char id[65], resource[90];
	int at, i;

	at = read_options(&options, count, words, "run");
	if (at == count)
		usage("docker: 'docker run' requires at least 1 argument\n\nUsage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]\n\nSee 'docker run --help' for more information");
	need_terminal(&options);
	find_values(&options);
	image = words[at++];
	add(&body, "{\"Image\":");
	add_quoted(&body, image);
	add_format(&body, ",\"Tty\":%s,\"OpenStdin\":%s,\"StdinOnce\":%s", options.terminal ? "true" : "false",
		   options.input ? "true" : "false", options.input && !options.detach ? "true" : "false");
	if (at < count)
		add_list(&body, "Cmd", words + at, count - at);
	if (options.entrypoint)
		add_list(&body, "Entrypoint", (char **)&options.entrypoint, 1);
	add_list(&body, "Env", options.environment, options.environment_count);
	if (options.directory) {
		add(&body, ",\"WorkingDir\":");
		add_quoted(&body, options.directory);
	}
	if (options.user) {
		add(&body, ",\"User\":");
		add_quoted(&body, options.user);
	}
	if (options.hostname) {
		add(&body, ",\"Hostname\":");
		add_quoted(&body, options.hostname);
	}
	add_format(&body, ",\"HostConfig\":{\"AutoRemove\":%s", options.remove ? "true" : "false");
	add_list(&body, "Binds", options.volumes, options.volume_count);
	add_ports(&body, &options);
	if (options.memory)
		add_format(&body, ",\"Memory\":%lld", bytes_in(options.memory));
	if (options.terminal)
		add_size(&body);
	add(&body, ",\"Devices\":[");
	for (i = 0; i < options.device_count; i++) {
		char *inside = strchr(options.devices[i], ':');

		if (inside)
			*inside++ = 0;
		add(&body, i ? ",{\"PathOnHost\":" : "{\"PathOnHost\":");
		add_quoted(&body, options.devices[i]);
		add(&body, ",\"PathInContainer\":");
		add_quoted(&body, inside ? inside : options.devices[i]);
		add(&body, ",\"CgroupPermissions\":\"rwm\"}");
	}
	add(&body, "]}}");
	add(&path, "/containers/create");
	if (options.name) {
		add(&path, "?name=");
		add_escaped(&path, options.name);
	}
	answer = request("POST", path.at, body.at);
	if (answer.status >= 400) {
		start_failure(message_of(&answer));
		return 125;
	}
	json = parse(answer.body.at);
	if (field(json, "Warnings"))
		for (each = field(json, "Warnings")->first; each; each = each->next)
			fprintf(stderr, "WARNING: %s\n", each->value);
	snprintf(id, sizeof(id), "%s", string_in(json, "Id"));
	snprintf(resource, sizeof(resource), "containers/%s", id);

	if (!options.detach) {
		path.size = 0;
		add_format(&path, "/%s/attach?stream=1&stdout=1&stderr=1%s", resource, options.input ? "&stdin=1" : "");
		stream = ask("POST", path.at, NULL, 1);
		/* Before the start: afterwards it may have gone. */
		path.size = 0;
		add_format(&path, "/%s/wait?condition=%s", resource, options.remove ? "removed" : "next-exit");
		end = ask("POST", path.at, NULL, 0);
	}
	path.size = 0;
	add_format(&path, "/%s/start", resource);
	answer = request("POST", path.at, NULL);
	if (answer.status >= 400)
		return start_failure(message_of(&answer));
	if (options.detach) {
		printf("%s\n", id);
		return 0;
	}
	if (options.terminal)
		send_size(resource);
	carry(&stream, options.input, options.terminal, resource);
	/* Its end, or that it was left running (Ctrl-P Ctrl-Q). */
	if (options.terminal) {
		path.size = 0;
		add_format(&path, "/%s/json", resource);
		answer = request("GET", path.at, NULL);
		if (answer.status < 400 && !strcmp(string_in(field(parse(answer.body.at), "State"), "Running"), "true"))
			return 0;
	}
	read_body(&end);
	return number_in(parse(end.body.at), "StatusCode");
}

static int execute(int count, char **words)
{
	struct options options = { 0 };
	struct text body = { 0 }, path = { 0 };
	struct answer answer, stream;
	const char *container;
	char resource[90], id[65];
	int at;

	at = read_options(&options, count, words, "exec");
	if (count - at < 2)
		usage("docker: 'docker exec' requires at least 2 arguments\n\nUsage:  docker exec [OPTIONS] CONTAINER COMMAND [ARG...]\n\nSee 'docker exec --help' for more information");
	need_terminal(&options);
	find_values(&options);
	container = words[at++];
	add_format(&body, "{\"Tty\":%s,\"AttachStdin\":%s,\"AttachStdout\":%s,\"AttachStderr\":%s", options.terminal ? "true" : "false",
		   options.input && !options.detach ? "true" : "false", options.detach ? "false" : "true",
		   options.detach ? "false" : "true");
	add_list(&body, "Cmd", words + at, count - at);
	add_list(&body, "Env", options.environment, options.environment_count);
	if (options.directory) {
		add(&body, ",\"WorkingDir\":");
		add_quoted(&body, options.directory);
	}
	if (options.user) {
		add(&body, ",\"User\":");
		add_quoted(&body, options.user);
	}
	if (options.terminal)
		add_size(&body);
	add(&body, "}");
	add(&path, "/containers/");
	add_escaped(&path, container);
	add(&path, "/exec");
	answer = request("POST", path.at, body.at);
	if (failed(&answer))
		return 1;
	snprintf(id, sizeof(id), "%s", string_in(parse(answer.body.at), "Id"));
	snprintf(resource, sizeof(resource), "exec/%s", id);
	path.size = 0;
	add_format(&path, "/%s/start", resource);
	if (options.detach) {
		answer = request("POST", path.at, "{\"Detach\":true}");
		return failed(&answer);
	}
	stream = ask("POST", path.at, options.terminal ? "{\"Detach\":false,\"Tty\":true}" : "{\"Detach\":false,\"Tty\":false}", 1);
	if (stream.status >= 400) {
		read_body(&stream);
		failed(&stream);
		return 1;
	}
	carry(&stream, options.input, options.terminal, resource);
	path.size = 0;
	add_format(&path, "/%s/json", resource);
	answer = request("GET", path.at, NULL);
	return number_in(parse(answer.body.at), "ExitCode");
}

/* stop, restart, kill, rm, start: one request for each name. */
static int each_container(const char *command, int count, char **words)
{
	int i, result = 0, force = 0, attach = 0, input = 0, tried = 0;
	const char *seconds = NULL, *signal = NULL;
	struct text path = { 0 }, names = { 0 };

	for (i = 0; i < count; i++) {
		char *word = words[i];
		struct answer answer;

		if (!strcmp(word, "-f") || !strcmp(word, "--force")) {
			force = 1;
			continue;
		}
		if (!strcmp(word, "-a") || !strcmp(word, "--attach")) {
			attach = 1;
			continue;
		}
		if (!strcmp(word, "-i") || !strcmp(word, "--interactive") || !strcmp(word, "-ai")) {
			attach = input = 1;
			continue;
		}
		if ((!strcmp(word, "-t") || !strcmp(word, "--time") || !strcmp(word, "--timeout")) && i + 1 < count) {
			seconds = words[++i];
			continue;
		}
		if ((!strcmp(word, "-s") || !strcmp(word, "--signal")) && i + 1 < count) {
			signal = words[++i];
			continue;
		}
		if (*word == '-') {
			fprintf(stderr, "unknown flag: %s\n", word);
			return 125;
		}
		tried++;
		if (attach) {
			struct answer stream, end;
			char resource[300];
			int terminal;

			snprintf(resource, sizeof(resource), "containers/%s", word);
			path.size = 0;
			add_format(&path, "/%s/json", resource);
			answer = request("GET", path.at, NULL);
			if (failed(&answer))
				return 1;
			terminal = !strcmp(string_in(field(parse(answer.body.at), "Config"), "Tty"), "true");
			path.size = 0;
			add_format(&path, "/%s/attach?stream=1&stdout=1&stderr=1%s", resource, input ? "&stdin=1" : "");
			stream = ask("POST", path.at, NULL, 1);
			path.size = 0;
			add_format(&path, "/%s/wait?condition=next-exit", resource);
			end = ask("POST", path.at, NULL, 0);
			path.size = 0;
			add_format(&path, "/%s/start", resource);
			answer = request("POST", path.at, NULL);
			if (failed(&answer))
				return 1;
			carry(&stream, input, terminal, resource);
			read_body(&end);
			return number_in(parse(end.body.at), "StatusCode");
		}
		path.size = 0;
		add(&path, "/containers/");
		add_escaped(&path, word);
		if (!strcmp(command, "rm")) {
			add(&path, force ? "?force=1" : "");
			answer = request("DELETE", path.at, NULL);
		} else {
			add_format(&path, "/%s", command);
			if (seconds)
				add_format(&path, "?t=%s", seconds);
			if (signal)
				add_format(&path, "?signal=%s", signal);
			answer = request("POST", path.at, NULL);
		}
		if (answer.status >= 400 && !(force && answer.status == 404 && !strcmp(command, "rm"))) {
			failed(&answer);
			add_format(&names, "%s%s", names.size ? ", " : "", word);
			result = 1;
		} else if (answer.status < 400) {
			printf("%s\n", word);
		}
	}
	if (!tried) {
		fprintf(stderr, "docker: 'docker %s' requires at least 1 argument\n\nUsage:  docker %s [OPTIONS] CONTAINER [CONTAINER...]\n\nSee 'docker %s --help' for more information\n",
			command, command, command);
		return 1;
	}
	if (result && !strcmp(command, "start"))
		fprintf(stderr, "failed to start containers: %s\n", names.at);
	return result;
}

/* A table as the docker command sets it: three spaces between the columns,
 * none of which is narrower than ten. */
#define COLUMNS 7

static int width(const char *text)
{
	int count = 0;

	for (; *text; text++)
		count += (*text & 0xc0) != 0x80;
	return count;
}

static void print_table(char *(*rows)[COLUMNS], int count, int columns)
{
	int widths[COLUMNS] = { 0 }, row, column, i;

	for (row = 0; row < count; row++)
		for (column = 0; column < columns; column++)
			if (width(rows[row][column]) + 3 > widths[column])
				widths[column] = width(rows[row][column]) + 3;
	for (row = 0; row < count; row++) {
		for (column = 0; column < columns; column++) {
			printf("%s", rows[row][column]);
			if (column == columns - 1)
				continue;
			for (i = width(rows[row][column]); i < (widths[column] < 10 ? 10 : widths[column]); i++)
				putchar(' ');
		}
		putchar('\n');
	}
}

static char *ago(long long since)
{
	struct text text = { 0 };
	long long seconds = time(NULL) - since, minutes = seconds / 60, hours = (seconds + 1800) / 3600;

	if (seconds < 1)
		add(&text, "Less than a second");
	else if (seconds == 1)
		add(&text, "1 second");
	else if (seconds < 60)
		add_format(&text, "%lld seconds", seconds);
	else if (minutes == 1)
		add(&text, "About a minute");
	else if (minutes < 60)
		add_format(&text, "%lld minutes", minutes);
	else if (hours == 1)
		add(&text, "About an hour");
	else if (hours < 48)
		add_format(&text, "%lld hours", hours);
	else if (hours < 24 * 14)
		add_format(&text, "%lld days", hours / 24);
	else if (hours < 24 * 60)
		add_format(&text, "%lld weeks", hours / 24 / 7);
	else if (hours < 24 * 365 * 2)
		add_format(&text, "%lld months", hours / 24 / 30);
	else
		add_format(&text, "%lld years", hours / 24 / 365);
	add(&text, " ago");
	return text.at;
}

static char *command_cell(const char *command, int whole)
{
	struct text text = { 0 };
	const char *at = command;
	int count = 0;

	add(&text, "\"");
	while (*at && (whole || width(command) <= 20 || count < 19)) {
		if (*at == '"' || *at == '\\')
			add(&text, "\\");
		if (*at == '\n')
			add(&text, "\\n");
		else
			add_bytes(&text, at, 1);
		at++;
		if ((*at & 0xc0) != 0x80)
			count++;
	}
	add(&text, *at ? "…\"" : "\"");
	return text.at;
}

static int list_containers(int count, char **words)
{
	static char *headings[COLUMNS] = { "CONTAINER ID", "IMAGE", "COMMAND", "CREATED", "STATUS", "PORTS", "NAMES" };
	struct text path = { 0 }, filters = { 0 };
	int i, all = 0, quiet = 0, whole = 0, limit = 0, rows = 1;
	char *(*cells)[COLUMNS];
	struct answer answer;
	struct json *each, *port;

	for (i = 0; i < count; i++) {
		char *word = words[i], *letter;

		if (!strcmp(word, "--no-trunc")) {
			whole = 1;
		} else if (!strcmp(word, "--all")) {
			all = 1;
		} else if (!strcmp(word, "--quiet")) {
			quiet = 1;
		} else if ((!strcmp(word, "-n") || !strcmp(word, "--last")) && i + 1 < count) {
			limit = atoi(words[++i]);
		} else if ((!strcmp(word, "-f") || !strcmp(word, "--filter")) && i + 1 < count) {
			char *value = strchr(words[++i], '=');

			if (value)
				*value++ = 0;
			add(&filters, filters.size ? "," : "{");
			add_quoted(&filters, words[i]);
			add(&filters, ":[");
			add_quoted(&filters, value ? value : "");
			add(&filters, "]");
		} else if (*word == '-' && word[strspn(word + 1, "aql") + 1] == 0) {
			for (letter = word + 1; *letter; letter++) {
				all |= *letter == 'a';
				quiet |= *letter == 'q';
				if (*letter == 'l')
					limit = 1;
			}
		} else {
			fprintf(stderr, "unknown shorthand flag or argument: %s\n\nUsage:  docker ps [OPTIONS]\n", word);
			return 125;
		}
	}
	add_format(&path, "/containers/json?all=%d", all);
	if (limit)
		add_format(&path, "&limit=%d", limit);
	if (filters.size) {
		add(&filters, "}");
		add(&path, "&filters=");
		add_escaped(&path, filters.at);
	}
	answer = request("GET", path.at, NULL);
	if (failed(&answer))
		return 1;
	each = parse(answer.body.at)->first;
	cells = allocate(NULL, sizeof(*cells));
	memcpy(cells[0], headings, sizeof(headings));
	for (; each; each = each->next) {
		char **row, *id = strdup(string_in(each, "Id"));
		struct text ports = { 0 };
		struct json *names = field(each, "Names");

		if (!whole && strlen(id) > 12)
			id[12] = 0;
		if (quiet) {
			puts(id);
			continue;
		}
		cells = allocate(cells, (rows + 1) * sizeof(*cells));
		row = cells[rows++];
		add(&ports, "");
		for (port = field(each, "Ports") ? field(each, "Ports")->first : NULL; port; port = port->next)
			add_format(&ports, "%s%s:%s->%s/%s", ports.size ? ", " : "", string_in(port, "IP"), string_in(port, "PublicPort"),
				   string_in(port, "PrivatePort"), string_in(port, "Type"));
		row[0] = id;
		row[1] = (char *)string_in(each, "Image");
		row[2] = command_cell(string_in(each, "Command"), whole);
		row[3] = ago(number_in(each, "Created"));
		row[4] = (char *)string_in(each, "Status");
		row[5] = ports.at;
		row[6] = names && names->first ? names->first->value + 1 : "";
	}
	if (!quiet)
		print_table(cells, rows, COLUMNS);
	return 0;
}

static int list_images(int count, char **words)
{
	static char *headings[COLUMNS] = { "REPOSITORY", "TAG", "IMAGE ID", "CREATED", "SIZE" };
	struct answer answer = request("GET", "/images/json", NULL);
	char *(*cells)[COLUMNS] = allocate(NULL, sizeof(*cells));
	int rows = 1, quiet = count && !strcmp(words[0], "-q");
	struct json *each, *tag;

	if (failed(&answer))
		return 1;
	memcpy(cells[0], headings, sizeof(headings));
	for (each = parse(answer.body.at)->first; each; each = each->next)
		for (tag = field(each, "RepoTags") ? field(each, "RepoTags")->first : NULL; tag; tag = tag->next) {
			char *id = strdup(string_in(each, "Id")), *name = tag->value, *colon = strrchr(name, ':');
			long long size = number_in(each, "Size");
			struct text text = { 0 };

			if (!strncmp(id, "sha256:", 7))
				id += 7;
			if (strlen(id) > 12)
				id[12] = 0;
			if (quiet) {
				puts(id);
				continue;
			}
			if (colon)
				*colon++ = 0;
			/* Three digits, as of 1.24MB */
			if (size < 1000000)
				add_format(&text, "%lldkB", (size + 500) / 1000);
			else if (size < 10000000)
				add_format(&text, "%lld.%02lldMB", size / 1000000, size / 10000 % 100);
			else if (size < 100000000)
				add_format(&text, "%lld.%lldMB", size / 1000000, size / 100000 % 10);
			else
				add_format(&text, "%lldMB", size / 1000000);
			cells = allocate(cells, (rows + 1) * sizeof(*cells));
			cells[rows][0] = name;
			cells[rows][1] = colon ? colon : "latest";
			cells[rows][2] = id;
			cells[rows][3] = ago(number_in(each, "Created"));
			cells[rows++][4] = text.at;
		}
	if (!quiet)
		print_table(cells, rows, 5);
	return 0;
}

static int show_logs(int count, char **words)
{
	const char *tail = "all", *container = NULL;
	struct text path = { 0 };
	struct answer answer;
	int i, follow = 0, terminal;

	for (i = 0; i < count; i++) {
		if (!strcmp(words[i], "-f") || !strcmp(words[i], "--follow"))
			follow = 1;
		else if ((!strcmp(words[i], "-n") || !strcmp(words[i], "--tail")) && i + 1 < count)
			tail = words[++i];
		else if (!strncmp(words[i], "--tail=", 7))
			tail = words[i] + 7;
		else
			container = words[i];
	}
	if (!container)
		usage("docker: 'docker logs' requires 1 argument\n\nUsage:  docker logs [OPTIONS] CONTAINER\n\nSee 'docker logs --help' for more information");
	add(&path, "/containers/");
	add_escaped(&path, container);
	add(&path, "/json");
	answer = request("GET", path.at, NULL);
	if (failed(&answer))
		return 1;
	terminal = !strcmp(string_in(field(parse(answer.body.at), "Config"), "Tty"), "true");
	path.size = 0;
	add(&path, "/containers/");
	add_escaped(&path, container);
	add_format(&path, "/logs?stdout=1&stderr=1&follow=%d&tail=", follow);
	add_escaped(&path, tail);
	answer = ask("GET", path.at, NULL, 0);
	if (answer.status >= 400) {
		read_body(&answer);
		return failed(&answer);
	}
	/* Nothing is sent, and the sending side stays open: it says that
	 * somebody still reads. */
	for (;;) {
		char piece[8192];
		ssize_t size;

		if (terminal) {
			write_all(1, answer.body.at, answer.body.size);
			answer.body.size = 0;
		} else {
			pass_frames(&answer.body);
		}
		size = read(answer.fd, piece, sizeof(piece));
		if (size < 0 && errno == EINTR)
			continue;
		if (size <= 0)
			return 0;
		add_bytes(&answer.body, piece, size);
	}
}

static int version(void)
{
	struct answer answer = request("GET", "/version", NULL);
	struct json *json = parse(answer.body.at);

	printf("Client:\n Version:           linux-pharo\n API version:       1.47\n OS/Arch:           linux/pharo\n\n"
	       "Server:\n Engine:\n  Version:          %s\n  API version:      %s (minimum version %s)\n  OS/Arch:          %s/%s\n",
	       string_in(json, "Version"), string_in(json, "ApiVersion"), string_in(json, "MinAPIVersion"), string_in(json, "Os"),
	       string_in(json, "Arch"));
	return 0;
}

static int info(void)
{
	struct answer answer = request("GET", "/info", NULL);
	struct json *json = parse(answer.body.at);

	printf("Server:\n Containers: %s\n Server Version: %s\n OSType: %s\n Name: %s\n", string_in(json, "Containers"),
	       string_in(json, "ServerVersion"), string_in(json, "OSType"), string_in(json, "Name"));
	return 0;
}

int main(int count, char **words)
{
	const char *command = count > 1 ? words[1] : "help";

	signal(SIGPIPE, SIG_IGN);
	setvbuf(stdout, NULL, _IOFBF, 4096);
	words += 2;
	count -= count > 1 ? 2 : 1;
	if (!strcmp(command, "container") && count) {
		command = *words++;
		count--;
		if (!strcmp(command, "ls"))
			command = "ps";
	}
	if (!strcmp(command, "run"))
		return run(count, words);
	if (!strcmp(command, "exec"))
		return execute(count, words);
	if (!strcmp(command, "ps"))
		return list_containers(count, words);
	if (!strcmp(command, "images"))
		return list_images(count, words);
	if (!strcmp(command, "logs"))
		return show_logs(count, words);
	if (!strcmp(command, "version") || !strcmp(command, "--version") || !strcmp(command, "-v"))
		return version();
	if (!strcmp(command, "info"))
		return info();
	if (!strcmp(command, "stop") || !strcmp(command, "restart") || !strcmp(command, "kill") || !strcmp(command, "rm") ||
	    !strcmp(command, "start"))
		return each_container(command, count, words);
	if (!strcmp(command, "help") || !strcmp(command, "--help")) {
		printf("Usage:  docker COMMAND\n\nCommands: run exec ps logs images start stop restart kill rm version info\n");
		return 0;
	}
	fprintf(stderr, "docker: unknown command: docker %s\n\nRun 'docker --help' for more information\n", command);
	return 1;
}
