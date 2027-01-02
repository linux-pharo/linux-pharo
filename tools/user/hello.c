// SPDX-License-Identifier: MIT
/*
 * The first program with a C library: printf with conversions, so that
 * the call goes through the library's formatting and its buffered output.
 * A constructor and a destructor, which the library calls around main().
 */
#include <stdio.h>

static int constructed;

__attribute__((constructor)) static void before(void)
{
	constructed++;
}

__attribute__((destructor)) static void after(void)
{
	printf("hello: %d constructor ran before main, and this is a destructor\n", constructed);
}

int main(int argc, char **argv)
{
	printf("hello from %s: printf works, %d argument%s, %d + %d = %d\n",
	       argv[0], argc - 1, argc == 2 ? "" : "s", 40, 2, 40 + 2);
	return 0;
}
