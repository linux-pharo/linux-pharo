// SPDX-License-Identifier: MIT
/*
 * The smallest /init: no C library, three system calls. It prints a line,
 * its arguments and its environment. Then it becomes /tests, which runs
 * the programs that use a C library, when the file system has one;
 * otherwise it exits with status 0.
 *
 * The machine has no trap instruction. A system call is a call of
 * __pharo_syscall(), a function the program declares and never defines:
 * the translator turns the call into a message to the kernel.
 * The program starts in _start() with the address of argc.
 *
 * The numbers are those of the kernel's generic system call table.
 */
#define NR_write	64
#define NR_exit		93
#define NR_execve	221

long __pharo_syscall(long nr, long a0, long a1, long a2, long a3, long a4,
		     long a5);

static const char greeting[] = "init: hello from user space\n";

/* A variable that starts as an address, and one that starts as zeros. */
static const char *message = greeting;
static unsigned int lines;

static unsigned long length(const char *s)
{
	unsigned long n = 0;

	while (s[n])
		n++;
	return n;
}

static void print(const char *s)
{
	__pharo_syscall(NR_write, 1, (long)s, length(s), 0, 0, 0);
}

static void print_line(const char *label, const char *s)
{
	print(label);
	print(s);
	print("\n");
	lines++;
}

static void print_number(const char *label, unsigned int n)
{
	char digits[11];
	char *p = digits + sizeof(digits) - 1;

	*p = 0;
	do {
		*--p = '0' + n % 10;
		n /= 10;
	} while (n);
	print_line(label, p);
}

void _start(long *sp)
{
	long argc = sp[0];
	char **argv = (char **)(sp + 1);
	char **envp = argv + argc + 1;
	void (*show)(const char *, const char *) = print_line;
	const char *next[2];
	long i;

	print(message);
	for (i = 0; i < argc; i++)
		show("init: argument ", argv[i]);
	for (i = 0; envp[i]; i++)
		show("init: environment ", envp[i]);
	print_number("init: lines printed ", lines);
	next[0] = "/tests";
	next[1] = 0;
	/* Comes back only when there is no such program. */
	__pharo_syscall(NR_execve, (long)next[0], (long)next, (long)envp, 0, 0, 0);
	__pharo_syscall(NR_exit, 0, 0, 0, 0, 0, 0);
	for (;;)
		;
}
