// SPDX-License-Identifier: MIT
/*
 * /init of the Linux that runs as the guest. Compiled with the nolibc of
 * the kernel tree, for the real processor, which it asks who made it.
 */
#include "nolibc.h"

int main(void)
{
	unsigned int version, level, i, unused;
	union {
		unsigned int word[3];
		char text[13];
	} vendor = { { 0 } };
	struct utsname system;
	char line[256];
	int length;

	/* The kernel is still sending what it printed while it started. */
	msleep(300);
	__asm__("cpuid" : "=a"(level), "=b"(vendor.word[0]), "=d"(vendor.word[1]),
		"=c"(vendor.word[2]) : "a"(0));
	__asm__("cpuid" : "=a"(version), "=b"(unused), "=c"(unused), "=d"(unused)
		: "a"(1), "c"(0));
	uname(&system);
	length = snprintf(line, sizeof(line),
			  "guest: %s %s on a %s processor, version 0x%x, process %d\n",
			  system.sysname, system.machine, vendor.text, version, getpid());
	write(1, line, length);
	for (length = 0, i = 2; i < 48; i++) {
		unsigned int d = 2;

		while (d * d <= i && i % d)
			d++;
		if (d * d > i)
			length += snprintf(line + length, sizeof(line) - length, "%d ", i);
	}
	line[length - 1] = '\n';
	write(1, line, length);
	/* What was written has to leave the serial port before the end. */
	msleep(300);
	reboot(LINUX_REBOOT_CMD_RESTART);
	return 1;
}
