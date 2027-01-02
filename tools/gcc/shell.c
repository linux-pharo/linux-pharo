/* The first program of the kernel that was built inside, compiled there as
 * well: a prompt that takes a few commands. It is written against the small C
 * library in the kernel's own sources (tools/include/nolibc). */
#include "nolibc.h"
#include <sys/utsname.h>

static void show(const char *path)
{
	char buffer[512];
	int file = open(path, O_RDONLY), size;

	if (file < 0) {
		printf("%s: no such file\n", path);
		return;
	}
	while ((size = read(file, buffer, sizeof(buffer))) > 0)
		write(1, buffer, size);
	close(file);
}

int main(void)
{
	char line[128];
	int at, size;

	mkdir("/proc", 0755);
	mount("proc", "/proc", "proc", 0, 0);
	printf("compiled by GCC %s inside a Pharo image\n", __VERSION__);
	for (;;) {
		write(1, "# ", 2);
		for (at = 0; at < (int)sizeof(line) - 1; at++) {
			size = read(0, line + at, 1);
			if (size <= 0 || line[at] == '\n' || line[at] == '\r')
				break;
		}
		line[at] = 0;
		if (!strcmp(line, "uname")) {
			struct utsname name;

			uname(&name);
			printf("%s %s %s %s\n", name.sysname, name.release, name.version, name.machine);
		} else if (!strcmp(line, "version")) {
			show("/proc/version");
		} else if (!strncmp(line, "cat ", 4)) {
			show(line + 4);
		} else if (!strncmp(line, "echo ", 5)) {
			printf("%s\n", line + 5);
		} else if (!strcmp(line, "exit") || size <= 0) {
			sync();
			reboot(RB_AUTOBOOT);
		} else if (*line) {
			printf("uname, version, cat FILE, echo WORDS, exit\n");
		}
	}
}
