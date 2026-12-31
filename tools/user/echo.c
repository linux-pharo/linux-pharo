// SPDX-License-Identifier: MIT
/*
 * Input from the console: read one line and print it back. The read
 * sleeps in the kernel until the line is complete.
 */
#include <stdio.h>
#include <string.h>

int main(void)
{
	char line[256];

	printf("echo: type a line\n");
	if (!fgets(line, sizeof(line), stdin)) {
		printf("echo: no line, the input ended\n");
		return 1;
	}
	line[strcspn(line, "\n")] = 0;
	printf("echo: read \"%s\", %d characters\n", line, (int)strlen(line));
	return 0;
}
