// SPDX-License-Identifier: GPL-2.0
/* See tasks.h. The archives are tar: what docker cp sends and takes. */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

#include "tasks.h"

#define BLOCK 512

struct header {
	char name[100], mode[8], owner[8], group[8], size[12], time[12], sum[8], type, target[100];
	char magic[6], version[2], owner_name[32], group_name[32], major[8], minor[8], prefix[155];
	char rest[12];
};

static char piece[16384];

int write_all(int fd, const void *data, uint32_t size)
{
	const char *from = data;
	ssize_t count;

	while (size) {
		count = write(fd, from, size);
		if (count < 0 && errno == EINTR)
			continue;
		if (count < 0)
			return -1;
		from += count;
		size -= count;
	}
	return 0;
}

static void number_text(char *to, unsigned long long number)
{
	char digits[24];
	int count = 0;

	do {
		digits[count++] = '0' + number % 10;
		number /= 10;
	} while (number);
	while (count)
		*to++ = digits[--count];
	*to = 0;
}

static void say(int fd, const char *text)
{
	write_all(fd, text, strlen(text));
}

static void say_number(int fd, unsigned long long number, const char *after)
{
	char text[24];

	number_text(text, number);
	say(fd, text);
	say(fd, after);
}

static int failed(void)
{
	say_number(2, errno, "\n");
	return 1;
}

int make_parents(char *path)
{
	char *slash = path;
	int result = 0;

	while (*slash && (slash = strchr(slash + 1, '/'))) {
		*slash = 0;
		result = mkdir(path, 0755);
		*slash = '/';
	}
	return result;
}

void make_directories(char *path)
{
	make_parents(path);
	mkdir(path, 0755);
}

/*
 * volume TARGET OPTIONS NAME: mount what the image serves over the standard
 * input and output. With a NAME it is one file in what is mounted: that is
 * mounted elsewhere, and the file put at TARGET. The mount lives as long as
 * this process and the machine.
 */
static int volume(char *target, const char *options, const char *name)
{
	/* A machine ends from one moment to the next: nothing that was
	 * written may still be on its way. */
	unsigned long flags = strcmp(options, "ro") ? MS_SYNCHRONOUS : MS_RDONLY;
	char whole[40] = "/dev/.volumes/", *file;
	int fd;

	if (*name) {
		number_text(whole + strlen(whole), getpid());
		make_directories(whole);
	} else {
		make_directories(target);
	}
	/* Without its page cache (cache=none) 9P would want the pages of a
	 * program's memory, which the kernel cannot have here. */
	if (mount("volume", *name ? whole : target, "9p", flags,
		  "trans=fd,rfdno=0,wfdno=1,version=9p2000.L,msize=65536,cache=mmap"))
		return failed();
	if (*name) {
		file = malloc(strlen(whole) + strlen(name) + 2);
		strcpy(file, whole);
		strcat(file, "/");
		strcat(file, name);
		make_parents(target);
		fd = open(target, O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
		if (fd >= 0)
			close(fd);
		if (mount(file, target, NULL, MS_BIND, NULL) ||
		    (flags == MS_RDONLY && mount(NULL, target, NULL, MS_BIND | MS_REMOUNT | flags, NULL)))
			return failed();
	}
	say(2, "0\n");
	close(2);
	for (;;)
		pause();
}

static void octal(char *to, int size, unsigned long long number)
{
	to[--size] = 0;
	while (size) {
		to[--size] = '0' + (number & 7);
		number >>= 3;
	}
}

static int put_header(struct header *header)
{
	unsigned int sum = 0, i;

	memcpy(header->magic, "ustar", 6);
	memcpy(header->version, "00", 2);
	memset(header->sum, ' ', 8);
	for (i = 0; i < BLOCK; i++)
		sum += ((unsigned char *)header)[i];
	octal(header->sum, 7, sum);
	return write_all(1, header, BLOCK);
}

static int put_padding(unsigned long long size)
{
	static const char zeros[BLOCK];

	return write_all(1, zeros, -size % BLOCK);
}

/* A name that does not fit is an entry before the one it is for (GNU). */
static int put_name(char *to, const char *name, char type)
{
	struct header header = { .name = "././@LongLink", .type = type };
	uint32_t size = strlen(name);

	if (size < 100) {
		memcpy(to, name, size);
		return 0;
	}
	memcpy(to, name, 100);
	octal(header.size, 12, size + 1);
	return put_header(&header) || write_all(1, name, size + 1) || put_padding(size + 1);
}

/* path, which is room for PATH_MAX, as the entry that begins at name. */
static int pack(char *path, const char *name)
{
	struct header header = { 0 };
	unsigned long long left;
	char target[4096];
	struct dirent *entry;
	struct stat status;
	size_t length = strlen(path);
	ssize_t count;
	DIR *directory;
	int fd;

	if (lstat(path, &status))
		return -1;
	octal(header.mode, 8, status.st_mode & 07777);
	octal(header.owner, 8, status.st_uid & 07777777);
	octal(header.group, 8, status.st_gid & 07777777);
	octal(header.time, 12, status.st_mtime);
	octal(header.size, 12, 0);
	if (S_ISDIR(status.st_mode)) {
		header.type = '5';
		strcpy(path + length, "/");
		if (put_name(header.name, name, 'L') || put_header(&header))
			return -1;
		directory = opendir(path);
		if (!directory)
			return -1;
		while ((entry = readdir(directory))) {
			if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, ".."))
				continue;
			if (length + strlen(entry->d_name) + 3 > 4096)
				continue;
			strcpy(path + length + 1, entry->d_name);
			/* What goes away meanwhile is left out. */
			if (pack(path, name) && errno != ENOENT)
				return -1;
		}
		closedir(directory);
		path[length] = 0;
		return 0;
	}
	if (S_ISLNK(status.st_mode)) {
		count = readlink(path, target, sizeof(target) - 1);
		if (count < 0)
			return -1;
		target[count] = 0;
		header.type = '2';
		return put_name(header.target, target, 'K') || put_name(header.name, name, 'L') || put_header(&header);
	}
	if (!S_ISREG(status.st_mode)) {
		if (S_ISSOCK(status.st_mode))
			return 0;
		header.type = S_ISCHR(status.st_mode) ? '3' : S_ISBLK(status.st_mode) ? '4' : '6';
		octal(header.major, 8, major(status.st_rdev));
		octal(header.minor, 8, minor(status.st_rdev));
		return put_name(header.name, name, 'L') || put_header(&header);
	}
	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	header.type = '0';
	octal(header.size, 12, status.st_size);
	if (put_name(header.name, name, 'L') || put_header(&header))
		return -1;
	/* As much as the header says, whatever happens to the file. */
	for (left = status.st_size; left; left -= count) {
		count = left < sizeof(piece) ? left : sizeof(piece);
		count = read(fd, piece, count);
		if (count <= 0) {
			count = left < sizeof(piece) ? left : sizeof(piece);
			memset(piece, 0, count);
		}
		if (write_all(1, piece, count))
			return -1;
	}
	close(fd);
	return put_padding(status.st_size);
}

static int pack_all(const char *from)
{
	static const char end[2 * BLOCK];
	static char path[4096];
	size_t length = strlen(from);
	const char *name;

	if (length >= sizeof(path) - 2) {
		errno = ENAMETOOLONG;
		return failed();
	}
	strcpy(path, from);
	while (length > 1 && path[length - 1] == '/')
		path[--length] = 0;
	name = strrchr(path, '/');
	name = name ? name + 1 : path;
	/* The root is called ".". */
	if (!*name) {
		strcpy(path, "/.");
		name = path + 1;
	}
	if (pack(path, name) || write_all(1, end, sizeof(end)))
		return failed();
	return 0;
}

/* Answers how much there was: less than size at the end of the input. */
static size_t read_all(void *to, size_t size)
{
	size_t there = 0;
	ssize_t count;

	while (there < size) {
		count = read(0, (char *)to + there, size - there);
		if (count < 0 && errno == EINTR)
			continue;
		if (count <= 0)
			break;
		there += count;
	}
	return there;
}

static unsigned long long number_in(const char *text, int size)
{
	unsigned long long number = 0;

	/* GNU's form for what eleven digits do not hold. */
	if (text[0] & 0x80) {
		number = text[0] & 0x3f;
		while (--size)
			number = number << 8 | (unsigned char)*++text;
		return number;
	}
	for (; size-- && *text; text++)
		if (*text >= '0' && *text <= '7')
			number = number << 3 | (*text - '0');
	return number;
}

/* The next size bytes as a string, and the padding after them. */
static char *read_text(unsigned long long size)
{
	char *text = size < 1 << 20 ? malloc(size + 1) : NULL;

	if (!text || read_all(text, size) < size || read_all(piece, -size % BLOCK) < -size % BLOCK)
		return NULL;
	text[size] = 0;
	return text;
}

/* Records "LENGTH KEY=VALUE\n". */
static void read_attributes(char *text, char **name, char **target, unsigned long long *size)
{
	char *end, *value;
	unsigned long length;

	while (*text) {
		length = strtoul(text, &end, 10);
		if (!length || length > strlen(text) || *end != ' ')
			return;
		text[length - 1] = 0;
		value = strchr(end, '=');
		if (!value)
			return;
		*value++ = 0;
		if (!strcmp(end + 1, "path"))
			*name = value;
		else if (!strcmp(end + 1, "linkpath"))
			*target = value;
		else if (!strcmp(end + 1, "size"))
			*size = strtoull(value, NULL, 10);
		text += length;
	}
}

/* Whether name stays below the directory that is unpacked to. */
static int goes_up(const char *name)
{
	for (; name; name = strchr(name, '/')) {
		while (*name == '/')
			name++;
		if (!strncmp(name, "..", 2) && (!name[2] || name[2] == '/'))
			return 1;
	}
	return 0;
}

static int unpack_entry(struct header *header, char *name, char *target, unsigned long long size)
{
	unsigned int mode = number_in(header->mode, 8) & 07777;
	uid_t owner = number_in(header->owner, 8);
	gid_t group = number_in(header->group, 8);
	struct timespec times[2] = { { .tv_nsec = UTIME_OMIT }, { .tv_sec = number_in(header->time, 12) } };
	dev_t device = makedev(number_in(header->major, 8), number_in(header->minor, 8));
	struct stat status;
	size_t count;
	int fd;

	while (*name == '/')
		name++;
	if (!*name)
		return 0;
	if (goes_up(name)) {
		errno = EINVAL;
		return -1;
	}
	make_parents(name);
	/* A directory stays; anything else makes room. */
	if (!lstat(name, &status) && !(header->type == '5' && S_ISDIR(status.st_mode)) &&
	    (S_ISDIR(status.st_mode) ? rmdir(name) : unlink(name)))
		return -1;
	switch (header->type) {
	case '5':
		if (mkdir(name, 0700) && errno != EEXIST)
			return -1;
		break;
	case '2':
		if (symlink(target, name))
			return -1;
		return lchown(name, owner, group);
	case '1':
		if (goes_up(target)) {
			errno = EINVAL;
			return -1;
		}
		while (*target == '/')
			target++;
		return link(target, name);
	case '3':
	case '4':
	case '6':
		if (mknod(name, mode | (header->type == '3' ? S_IFCHR : header->type == '4' ? S_IFBLK : S_IFIFO), device))
			return -1;
		break;
	case '0':
	case '7':
	case 0:
		fd = open(name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
		if (fd < 0)
			return -1;
		while (size) {
			count = size < sizeof(piece) ? size : sizeof(piece);
			if (read_all(piece, count) < count || write_all(fd, piece, count))
				return -1;
			size -= count;
		}
		close(fd);
		break;
	default:
		return 0;
	}
	if (lchown(name, owner, group) || chmod(name, mode))
		return -1;
	utimensat(AT_FDCWD, name, times, AT_SYMLINK_NOFOLLOW);
	return 0;
}

struct directory {
	struct directory *next;
	time_t time;
	char name[1];
};

static int unpack(const char *directory)
{
	char *name = NULL, *target = NULL, *text;
	unsigned long long size, given = 0;
	struct directory *directories = NULL, *last;
	char short_name[260], short_target[101];
	struct header header;

	if (chdir(directory))
		return failed();
	while (read_all(&header, BLOCK) == BLOCK && header.name[0]) {
		size = given ? given : number_in(header.size, 12);
		if (header.type == 'L' || header.type == 'K' || header.type == 'x' || header.type == 'g') {
			text = read_text(size);
			if (!text)
				return failed();
			if (header.type == 'L')
				name = text;
			else if (header.type == 'K')
				target = text;
			else if (header.type == 'x')
				read_attributes(text, &name, &target, &given);
			continue;
		}
		if (!name) {
			*short_name = 0;
			if (!memcmp(header.magic, "ustar", 6) && *header.prefix) {
				strncat(short_name, header.prefix, 155);
				strcat(short_name, "/");
			}
			strncat(short_name, header.name, 100);
			name = short_name;
		}
		if (!target) {
			*short_target = 0;
			strncat(short_target, header.target, 100);
			target = short_target;
		}
		if (header.type == '5' || (header.type >= '1' && header.type <= '4'))
			size = 0;
		if (unpack_entry(&header, name, target, size))
			return failed();
		/* What is put into a directory changes its time. */
		if (header.type == '5' && (last = malloc(sizeof(*last) + strlen(name)))) {
			strcpy(last->name, name);
			last->time = number_in(header.time, 12);
			last->next = directories;
			directories = last;
		}
		if (read_all(piece, -size % BLOCK) < -size % BLOCK)
			break;
		name = target = NULL;
		given = 0;
	}
	for (last = directories; last; last = last->next) {
		struct timespec times[2] = { { .tv_nsec = UTIME_OMIT }, { .tv_sec = last->time } };
		const char *name = last->name;

		while (*name == '/')
			name++;
		utimensat(AT_FDCWD, *name ? name : ".", times, 0);
	}
	/* Whoever sends is not to find the pipe closed. */
	while (read_all(piece, sizeof(piece)) == sizeof(piece))
		;
	return 0;
}

/* One line: mode, size, time and, after a space, the target of a link. */
static int say_status(const char *path)
{
	struct stat status;
	ssize_t count = 0;

	if (lstat(path, &status))
		return failed();
	if (S_ISLNK(status.st_mode))
		count = readlink(path, piece, sizeof(piece));
	say_number(1, status.st_mode, " ");
	say_number(1, status.st_size, " ");
	say_number(1, status.st_mtime, " ");
	write_all(1, piece, count > 0 ? count : 0);
	return 0;
}

static void copy_out(const char *path)
{
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	ssize_t count;

	while (fd >= 0 && (count = read(fd, piece, sizeof(piece))) > 0)
		write_all(1, piece, count);
	if (fd >= 0)
		close(fd);
}

/* The files of /proc as they are, and a line with how many processes there
 * are besides this one. */
static int say_usage(void)
{
	DIR *directory = opendir("/proc");
	struct dirent *entry;
	int count = 0;

	while (directory && (entry = readdir(directory)))
		if (entry->d_name[0] >= '0' && entry->d_name[0] <= '9')
			count++;
	say(1, "processes ");
	say_number(1, count - 1, "\n");
	copy_out("/proc/stat");
	copy_out("/proc/meminfo");
	copy_out("/proc/net/dev");
	return 0;
}

int run_task(enum task task, char **arguments)
{
	switch (task) {
	case TASK_VOLUME:
		return volume(arguments[0], arguments[1], arguments[2]);
	case TASK_PACK:
		return pack_all(arguments[0]);
	case TASK_UNPACK:
		return unpack(arguments[0]);
	case TASK_STAT:
		return say_status(arguments[0]);
	case TASK_USAGE:
		return say_usage();
	}
	return 1;
}
