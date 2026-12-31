// SPDX-License-Identifier: MIT
/*
 * The first program with a C library: printf with conversions, so that
 * the call goes through the library's formatting and its buffered output.
 */
#include <stdio.h>

int main(int argc, char **argv)
{
	printf("hello from %s: printf works, %d argument%s, %d + %d = %d\n",
	       argv[0], argc - 1, argc == 2 ? "" : "s", 40, 2, 40 + 2);
	return 0;
}
