// SPDX-License-Identifier: MIT
/*
 * A program without a C library that forks, to try decision 0018 before the
 * kernel has fork: the parent and the child both go on from the middle of a
 * chain of calls, each with its own memory at the same addresses.
 *
 *	fork chain DEPTH MODE	fork DEPTH + 1 calls deep and return through all of them
 *	fork unwind		fork below an unwind context and below a handler context
 *	fork handler		fork inside the handler block of an exception
 *	fork block		fork inside a block that returns from its method
 *	fork jump		fork, then longjmp to a setjmp made before it
 *	fork wide		fork below a function with more values than a method has temporaries
 *	fork ping ROUNDS BYTES	parent and child take turns ROUNDS times, with BYTES of memory each
 *	fork shell ROUNDS BYTES DEPTH	fork a child that ends at once and wait for it, ROUNDS times
 *
 * Every scenario prints lines that start with "parent:" or "child:". The
 * child exits with status 7 when it found no error.
 *
 * It runs on LPForkKernel (src/), which answers the system calls. The
 * __test_ functions are answered by the program's own class, in Smalltalk.
 */
#define NR_write	64
#define NR_exit		93
#define NR_sched_yield	124
#define NR_clone	220
#define NR_mmap		222
#define NR_wait4	260

#define SIGCHLD		17
#define CLONE_VM	0x100
#define CLONE_VFORK	0x4000

/* MODE of the chain scenario, added up. */
#define MARK		1	/* the child writes to a variable in every frame */
#define INTERLEAVE	2	/* parent and child take turns at every return */
#define VFORK		4	/* vfork in place of fork */

long __pharo_syscall(long nr, long a0, long a1, long a2, long a3, long a4,
		     long a5);

long __test_ensure(long (*fn)(long), long arg);
long __test_ensure_runs(void);
long __test_catch(long (*fn)(long), long arg);
long __test_raise(long code);
long __test_handler(long (*fn)(long), long arg);
long __test_block_return(long (*fn)(long), long arg);
long __test_setjmp(long id);
long __test_longjmp(long id, long value);
long __test_claim_size(void);

/* Read before and after every call: the compiler cannot know its value. */
static volatile unsigned int seed = 12345;
static unsigned int errors;

static long sys3(long nr, long a0, long a1, long a2)
{
	return __pharo_syscall(nr, a0, a1, a2, 0, 0, 0);
}

static void yield(void)
{
	sys3(NR_sched_yield, 0, 0, 0);
}

/* One line, one write: "parent: WHAT N" or "child: WHAT N". */
static void say(unsigned int side, const char *what, unsigned int n)
{
	char line[96];
	char digits[11];
	char *p = line;
	char *d = digits + sizeof(digits);
	const char *s;

	for (s = side ? "child: " : "parent: "; *s; s++)
		*p++ = *s;
	for (s = what; *s; s++)
		*p++ = *s;
	*p++ = ' ';
	do {
		*--d = '0' + n % 10;
		n /= 10;
	} while (n);
	while (d < digits + sizeof(digits))
		*p++ = *d++;
	*p++ = '\n';
	sys3(NR_write, 1, (long)line, p - line);
}

/* The child exits; the parent waits for it, says how it ended, and exits. */
static void finish(unsigned int side)
{
	int status = 0;

	say(side, "errors", errors);
	if (side)
		sys3(NR_exit, errors ? 1 : 7, 0, 0);
	sys3(NR_wait4, -1, (long)&status, 0);
	say(side, "child exited with", (status >> 8) & 255);
	sys3(NR_exit, errors ? 1 : 0, 0, 0);
}

/* 1 in the child, 0 in the parent. */
static __attribute__((noinline)) unsigned int fork_side(unsigned int mode)
{
	long flags = mode & VFORK ? CLONE_VM | CLONE_VFORK | SIGCHLD : SIGCHLD;

	return sys3(NR_clone, flags, 0, 0) == 0;
}

/*
 * chain: every frame has a variable in memory (its address is passed down)
 * and a value that stays in a temporary of the method across the call. The
 * result carries the side in its lowest bit and a sum over the frames above.
 */
struct link {
	unsigned int value;
	struct link *up;
};

static unsigned int link_value(unsigned int level)
{
	return (level * 2654435761u) >> 1;
}

static __attribute__((noinline)) unsigned int bottom(struct link *up, unsigned int mode)
{
	unsigned int side = fork_side(mode);
	struct link *link;

	if (side && (mode & MARK))
		for (link = up; link; link = link->up)
			link->value |= 0x80000000u;
	return side;
}

static __attribute__((noinline)) unsigned int descend(unsigned int level, unsigned int depth,
						      struct link *up, unsigned int mode)
{
	struct link here;
	unsigned int kept = seed + level;
	unsigned int below, side, expected;

	here.value = link_value(level);
	here.up = up;
	below = level == depth ? bottom(&here, mode) : descend(level + 1, depth, &here, mode);
	side = below & 1;
	if (mode & INTERLEAVE)
		yield();
	if (kept != seed + level)
		errors++;
	expected = link_value(level);
	if (side && (mode & MARK))
		expected |= 0x80000000u;
	if (here.value != expected)
		errors++;
	return ((below >> 1) * 31 + level + side) * 2 + side;
}

/* Use the stack as any later call would. */
static __attribute__((noinline)) void scribble(void)
{
	volatile unsigned char waste[2048];
	unsigned int i;

	for (i = 0; i < sizeof(waste); i++)
		waste[i] = 0xff;
}

static void scenario_chain(unsigned int depth, unsigned int mode)
{
	unsigned int result = descend(0, depth, 0, mode);
	unsigned int side = result & 1;
	unsigned int sum = 0, level;

	for (level = depth + 1; level-- > 0;)
		sum = sum * 31 + level + side;
	if (result != sum * 2 + side) {
		errors++;
		say(side, "wrong result", result);
	}
	say(side, "calls returned from", depth + 1);
	if (side)
		scribble();
	finish(side);
}

/* unwind: an ensure: and an on:do: between the frames, left in both ways. */
static long fork_and_add(long arg)
{
	return arg + fork_side(0);
}

static long fork_and_raise(long arg)
{
	__test_raise(arg + fork_side(0));
	return 0;
}

static long raise_below_ensure(long arg)
{
	return __test_ensure(fork_and_raise, arg);
}

static void scenario_unwind(void)
{
	unsigned int value = __test_ensure(fork_and_add, 100);
	unsigned int side = value - 100;

	say(side, "returned through ensure", value);
	say(side, "ensure blocks run", __test_ensure_runs());
	if (side)
		sys3(NR_exit, 7, 0, 0);
	sys3(NR_wait4, -1, 0, 0);

	value = __test_catch(raise_below_ensure, 200);
	side = value - 200;
	say(side, "caught", value);
	say(side, "ensure blocks run", __test_ensure_runs());
	finish(side);
}

static void scenario_handler(void)
{
	unsigned int value = __test_handler(fork_and_add, 300);
	unsigned int side = value - 300;

	say(side, "returned from handler block", value);
	finish(side);
}

static void scenario_block(void)
{
	unsigned int value = __test_block_return(fork_and_add, 400);
	unsigned int side = value - 401;

	say(side, "returned by block", value);
	finish(side);
}

/* jump: what a shell does, a longjmp in the child to a setjmp of the parent. */
static __attribute__((noinline)) long fork_and_jump(long arg)
{
	__test_longjmp(7, arg + fork_side(0));
	return 0;
}

static __attribute__((noinline)) long two_calls_down(long arg)
{
	return fork_and_jump(arg) + seed;
}

static void scenario_jump(void)
{
	unsigned int value = __test_setjmp(7);
	unsigned int side;

	if (!value)
		two_calls_down(500);
	side = value - 500;
	say(side, "longjmp passed", value);
	finish(side);
}

/*
 * wide: 48 values alive across the fork and across two switches. A method
 * has fewer temporaries, so the translator keeps the rest in an Array that
 * the context points to.
 */
#define WIDE(X) \
	X(0) X(1) X(2) X(3) X(4) X(5) X(6) X(7) X(8) X(9) X(10) X(11) \
	X(12) X(13) X(14) X(15) X(16) X(17) X(18) X(19) X(20) X(21) X(22) X(23) \
	X(24) X(25) X(26) X(27) X(28) X(29) X(30) X(31) X(32) X(33) X(34) X(35) \
	X(36) X(37) X(38) X(39) X(40) X(41) X(42) X(43) X(44) X(45) X(46) X(47)
#define DECLARE(n) unsigned int v##n = seed + n;
#define UPDATE(n) v##n = v##n * 3 + side + n;
#define SUM(n) sum = sum * 31 + v##n;

__attribute__((noinline)) unsigned int wide(void)
{
	unsigned int side, n, sum = 0, expected = 0;

	WIDE(DECLARE)
	side = fork_side(0);
	yield();
	WIDE(UPDATE)
	yield();
	WIDE(SUM)
	for (n = 0; n < 48; n++)
		expected = expected * 31 + (seed + n) * 3 + side + n;
	if (sum != expected)
		errors++;
	return side;
}

static void scenario_wide(void)
{
	unsigned int side = wide();

	say(side, "values kept", 48);
	finish(side);
}

/* Map memory until a fork would copy BYTES, and write to every page of it. */
static char *ballast(unsigned int bytes, unsigned int *size)
{
	unsigned int now = __test_claim_size();
	char *memory;
	unsigned int i;

	*size = bytes > now ? (bytes - now) & ~4095u : 0;
	if (!*size)
		return 0;
	memory = (char *)__pharo_syscall(NR_mmap, 0, *size, 3, 0x22, -1, 0);
	for (i = 0; i < *size; i += 4096)
		memory[i] = 1;
	return memory;
}

/* ping: both keep running. Each counts in its own memory. */
static void scenario_ping(unsigned int rounds, unsigned int bytes)
{
	static unsigned int counter;
	unsigned int size, side, i;
	char *memory = ballast(bytes, &size);

	side = fork_side(0);
	for (i = 0; i < rounds; i++) {
		counter++;
		if (memory)
			memory[size - 1] = side + 1;
		yield();
		if (memory && memory[size - 1] != (char)(side + 1))
			errors++;
	}
	if (counter != rounds)
		errors++;
	say(side, "rounds counted", counter);
	finish(side);
}

/*
 * shell: what a shell does for one command, without the command. The child
 * exits where it would call execve; both drop its claim on the memory.
 */
static __attribute__((noinline)) unsigned int commands(unsigned int level, unsigned int depth,
						       struct link *up, unsigned int rounds)
{
	struct link here;
	unsigned int i;

	here.value = level;
	here.up = up;
	if (level < depth)
		return commands(level + 1, depth, &here, rounds) + here.value - level;
	for (i = 0; i < rounds; i++) {
		if (fork_side(0))
			sys3(NR_exit, 0, 0, 0);
		sys3(NR_wait4, -1, 0, 0);
	}
	return i;
}

static void scenario_shell(unsigned int rounds, unsigned int bytes, unsigned int depth)
{
	unsigned int size;

	ballast(bytes, &size);
	say(0, "commands run", commands(0, depth, 0, rounds));
	sys3(NR_exit, 0, 0, 0);
}

/*
 * Not scenarios: copies that the experiment times by calling them directly.
 * The lengths are multiples of 4.
 */
void copy_words(unsigned int *to, const unsigned int *from, unsigned int bytes)
{
	unsigned int i;

	for (i = 0; i < bytes / 4; i++)
		to[i] = from[i];
}

void exchange_words(unsigned int *a, unsigned int *b, unsigned int bytes)
{
	unsigned int i;

	for (i = 0; i < bytes / 4; i++) {
		unsigned int word = a[i];

		a[i] = b[i];
		b[i] = word;
	}
}

void copy_builtin(void *to, const void *from, unsigned int bytes)
{
	__builtin_memcpy(to, from, bytes);
}

/*
 * What the kernel does today to take a string from a program, in the way
 * of lib/strncpy_from_user.c: a word at a time until one holds a zero
 * byte. Answers the length without the zero, or max.
 */
unsigned int copy_string(char *to, const char *from, unsigned int max)
{
	unsigned int done = 0;

	while (max - done >= 4) {
		unsigned int word = *(const unsigned int *)(from + done);

		*(unsigned int *)(to + done) = word;
		if ((word - 0x01010101u) & ~word & 0x80808080u) {
			while (from[done])
				done++;
			return done;
		}
		done += 4;
	}
	while (done < max) {
		char c = from[done];

		to[done] = c;
		if (!c)
			return done;
		done++;
	}
	return done;
}

static unsigned int number(const char *s)
{
	unsigned int n = 0;

	while (*s >= '0' && *s <= '9')
		n = n * 10 + (*s++ - '0');
	return n;
}

void _start(long *sp)
{
	long argc = sp[0];
	char **argv = (char **)(sp + 1);
	char scenario = argc > 1 ? argv[1][0] : 0;
	unsigned int a = argc > 2 ? number(argv[2]) : 0;
	unsigned int b = argc > 3 ? number(argv[3]) : 0;
	unsigned int c = argc > 4 ? number(argv[4]) : 0;

	if (scenario == 'c')
		scenario_chain(a, b);
	if (scenario == 'u')
		scenario_unwind();
	if (scenario == 'h')
		scenario_handler();
	if (scenario == 'b')
		scenario_block();
	if (scenario == 'j')
		scenario_jump();
	if (scenario == 'w')
		scenario_wide();
	if (scenario == 'p')
		scenario_ping(a, b);
	if (scenario == 's')
		scenario_shell(a, b, c);
	sys3(NR_exit, 99, 0, 0);
	for (;;)
		;
}
