// SPDX-License-Identifier: MIT
/*
 * POSIX threads. Every line printed is the same on every run and on every
 * Linux: build this file for the machine you are at and compare.
 *
 *   /threads [PART...]      (default: all of them)
 */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <semaphore.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define CHECK(call) do { int e_ = (call); if (e_) { \
	printf("threads: line %d: %s\n", __LINE__, strerror(e_)); exit(1); } } while (0)

/* Every musl has these of its compiler, not every one <stdatomic.h>. */
#define add(variable, n) __atomic_fetch_add(variable, n, __ATOMIC_SEQ_CST)
#define load(variable) __atomic_load_n(variable, __ATOMIC_SEQ_CST)

/* Create and join: an argument goes in, a result comes out. */
static void *square(void *argument)
{
	long n = (long)argument;

	return (void *)(n * n);
}

static void join(void)
{
	pthread_t threads[8];
	long i, sum = 0;
	void *result;

	for (i = 0; i < 8; i++)
		CHECK(pthread_create(&threads[i], NULL, square, (void *)i));
	for (i = 0; i < 8; i++) {
		CHECK(pthread_join(threads[i], &result));
		sum += (long)result;
	}
	printf("threads: 8 threads joined, the sum of their results is %ld\n", sum);
}

/*
 * A mutex that two threads want 10,000 times each. The variable is read and
 * written with something in between, so that an unprotected count comes out
 * short when a thread is taken off the processor there.
 */
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static volatile long counter;
static long atomic_counter;

static __attribute__((noinline)) long plus_one(long n)
{
	return n + 1;
}

static void *count(void *argument)
{
	int i;

	(void)argument;
	for (i = 0; i < 10000; i++) {
		pthread_mutex_lock(&lock);
		counter = plus_one(counter);
		pthread_mutex_unlock(&lock);
		add(&atomic_counter, 1);
	}
	return NULL;
}

static void mutex(void)
{
	pthread_t a, b;

	CHECK(pthread_create(&a, NULL, count, NULL));
	CHECK(pthread_create(&b, NULL, count, NULL));
	CHECK(pthread_join(a, NULL));
	CHECK(pthread_join(b, NULL));
	printf("threads: two threads counted to %ld under a mutex, to %ld atomically\n",
	       counter, load(&atomic_counter));
}

/* Two threads that take turns through a condition variable. */
static pthread_cond_t turned = PTHREAD_COND_INITIALIZER;
static int turn, turns[2];

static void *take_turns(void *argument)
{
	int me = (int)(long)argument, i;

	pthread_mutex_lock(&lock);
	for (i = 0; i < 500; i++) {
		while (turn != me)
			pthread_cond_wait(&turned, &lock);
		turns[me]++;
		turn = !me;
		pthread_cond_signal(&turned);
	}
	pthread_mutex_unlock(&lock);
	return NULL;
}

static void condition(void)
{
	pthread_t a, b;
	struct timespec until;
	int error;

	CHECK(pthread_create(&a, NULL, take_turns, (void *)0));
	CHECK(pthread_create(&b, NULL, take_turns, (void *)1));
	CHECK(pthread_join(a, NULL));
	CHECK(pthread_join(b, NULL));
	printf("threads: %d and %d turns through a condition variable\n", turns[0], turns[1]);

	clock_gettime(CLOCK_REALTIME, &until);
	until.tv_nsec += 20000000;
	if (until.tv_nsec >= 1000000000) {
		until.tv_nsec -= 1000000000;
		until.tv_sec++;
	}
	pthread_mutex_lock(&lock);
	do
		error = pthread_cond_timedwait(&turned, &lock, &until);
	while (!error);
	pthread_mutex_unlock(&lock);
	printf("threads: a wait that nobody ends: %s\n", strerror(error));
}

/* Variables of a thread's own: initialized, zero, aligned, and by key. */
static _Thread_local int own = 7;
static _Thread_local char own_text[40];
static _Thread_local _Alignas(64) int own_aligned = 3;
static pthread_key_t key;
static int destroyed;

static void destroy(void *value)
{
	add(&destroyed, (int)(long)value);
}

static void *use_own(void *argument)
{
	long me = (long)argument;
	int i;

	CHECK(pthread_setspecific(key, (void *)me));
	for (i = 0; i < 100; i++) {
		own += (int)me;
		sched_yield();
	}
	snprintf(own_text, sizeof(own_text), "%ld:%d:%ld", me, own,
		 (long)pthread_getspecific(key));
	errno = (int)me;
	sched_yield();
	if ((unsigned long)&own_aligned % 64 || own_aligned != 3 || errno != me)
		return NULL;
	return strdup(own_text);
}

static void local(void)
{
	pthread_t threads[3];
	void *text;
	long i;

	CHECK(pthread_key_create(&key, destroy));
	for (i = 0; i < 3; i++)
		CHECK(pthread_create(&threads[i], NULL, use_own, (void *)(i + 1)));
	printf("threads: variables of their own:");
	for (i = 0; i < 3; i++) {
		CHECK(pthread_join(threads[i], &text));
		printf(" %s", text ? (char *)text : "wrong");
		free(text);
	}
	printf(", here %d \"%s\", keys destroyed %d\n", own, own_text, load(&destroyed));
}

/* Threads that nobody joins, more of them than may run at once. */
static sem_t room, over;

static void *detached(void *argument)
{
	(void)argument;
	sem_post(&over);
	sem_post(&room);
	return NULL;
}

static void detach(void)
{
	pthread_attr_t attributes;
	pthread_t thread;
	int i;

	CHECK(pthread_attr_init(&attributes));
	CHECK(pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED));
	sem_init(&room, 0, 4);
	sem_init(&over, 0, 0);
	for (i = 0; i < 100; i++) {
		sem_wait(&room);
		CHECK(pthread_create(&thread, &attributes, detached, NULL));
	}
	for (i = 0; i < 100; i++)
		sem_wait(&over);
	printf("threads: 100 detached threads were there\n");
}

/* malloc, free and printf from four threads. The memory has to grow. */
static pthread_barrier_t barrier;

static void *allocate(void *argument)
{
	long me = (long)argument, wrong = 0;
	char *blocks[64] = { 0 };
	unsigned int random = (unsigned int)me, i, j, size;

	pthread_barrier_wait(&barrier);
	for (i = 0; i < 1000; i++) {
		char **block = &blocks[(random = random * 1103515245 + 12345) >> 26];

		if (*block)
			for (j = 1; j < 9; j++)
				wrong += (*block)[j] != (char)me;
		free(*block);
		size = 16 + (random >> 8 & 0xfff);
		if (i % 250 == 0)
			size += 200000;
		*block = malloc(size);
		if (!*block)
			return (void *)-1;
		memset(*block, (int)me, size);
	}
	for (i = 0; i < 64; i++)
		free(blocks[i]);
	/* One line each, in the order of their numbers. */
	pthread_mutex_lock(&lock);
	while (turn != me)
		pthread_cond_wait(&turned, &lock);
	printf("threads: thread %ld allocated 1000 blocks\n", me);
	turn++;
	pthread_cond_broadcast(&turned);
	pthread_mutex_unlock(&lock);
	return (void *)wrong;
}

static void memory(void)
{
	pthread_t threads[4];
	long i, wrong = 0;
	void *result;

	turn = 0;
	CHECK(pthread_barrier_init(&barrier, NULL, 4));
	for (i = 0; i < 4; i++)
		CHECK(pthread_create(&threads[i], NULL, allocate, (void *)i));
	for (i = 0; i < 4; i++) {
		CHECK(pthread_join(threads[i], &result));
		wrong += (long)result;
	}
	printf("threads: %ld bytes in them were another's\n", wrong);
}

/* A reader-writer lock, and once. */
static pthread_rwlock_t shared = PTHREAD_RWLOCK_INITIALIZER;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int pair[2], onces;

static void first(void)
{
	onces++;
}

static void *read_or_write(void *argument)
{
	long writes = (long)argument, torn = 0;
	int i;

	CHECK(pthread_once(&once, first));
	for (i = 0; i < 2000; i++) {
		if (writes) {
			pthread_rwlock_wrlock(&shared);
			pair[0] = (int)plus_one(pair[0]);
			pair[1] = (int)plus_one(pair[1]);
		} else {
			pthread_rwlock_rdlock(&shared);
			torn += pair[0] != (int)plus_one(pair[1]) - 1;
		}
		pthread_rwlock_unlock(&shared);
	}
	return (void *)torn;
}

static void rwlock(void)
{
	pthread_t threads[4];
	long i, torn = 0;
	void *result;

	for (i = 0; i < 4; i++)
		CHECK(pthread_create(&threads[i], NULL, read_or_write, (void *)(i & 1)));
	for (i = 0; i < 4; i++) {
		CHECK(pthread_join(threads[i], &result));
		torn += (long)result;
	}
	printf("threads: two writers wrote %d and %d, two readers saw %ld torn pairs, once ran %d time\n",
	       pair[0], pair[1], torn, onces);
}

/* Signals go to the thread they are sent to, a jump stays in its thread. */
static _Thread_local sigjmp_buf jump;
static _Thread_local volatile sig_atomic_t signals_here;
static sem_t ready;

static void on_signal(int number)
{
	signals_here++;
	if (number == SIGUSR2)
		siglongjmp(jump, 1);
}

static void *take_signals(void *argument)
{
	volatile int jumps = 0;

	(void)argument;
	if (sigsetjmp(jump, 1))
		jumps++;
	sem_post(&ready);
	while (jumps < 3) {
	}
	return (void *)(long)(jumps * 10 + signals_here);
}

static void signals(void)
{
	struct sigaction action = { .sa_handler = on_signal };
	pthread_t threads[2];
	void *results[2];
	int i;

	sigaction(SIGUSR1, &action, NULL);
	sigaction(SIGUSR2, &action, NULL);
	sem_init(&ready, 0, 0);
	for (i = 0; i < 2; i++)
		CHECK(pthread_create(&threads[i], NULL, take_signals, NULL));
	sem_wait(&ready);
	sem_wait(&ready);
	for (i = 0; i < 6; i++) {
		CHECK(pthread_kill(threads[i & 1], SIGUSR2));
		sem_wait(&ready);
	}
	CHECK(pthread_kill(pthread_self(), SIGUSR1));
	for (i = 0; i < 2; i++)
		CHECK(pthread_join(threads[i], &results[i]));
	printf("threads: signals and jumps in the threads %ld and %ld, signals here %d\n",
	       (long)results[0], (long)results[1], (int)signals_here);
}

/* Cancellation: in a system call that waits, in a loop, and put off. */
static int fds[2];
static int cleaned;

static void clean(void *argument)
{
	add(&cleaned, (int)(long)argument);
}

static void *wait_in_read(void *argument)
{
	char c;

	(void)argument;
	pthread_cleanup_push(clean, (void *)1);
	sem_post(&ready);
	if (read(fds[0], &c, 1) != 1)
		c = 0;
	pthread_cleanup_pop(1);
	return NULL;
}

static void *wait_in_condition(void *argument)
{
	(void)argument;
	pthread_mutex_lock(&lock);
	pthread_cleanup_push((void (*)(void *))clean, (void *)10);
	sem_post(&ready);
	turn = -1;
	while (turn < 0)
		pthread_cond_wait(&turned, &lock);
	pthread_cleanup_pop(1);
	pthread_mutex_unlock(&lock);
	return NULL;
}

static void *wait_nowhere(void *argument)
{
	(void)argument;
	pthread_setcanceltype(PTHREAD_CANCEL_ASYNCHRONOUS, NULL);
	pthread_cleanup_push(clean, (void *)100);
	sem_post(&ready);
	for (;;) {
	}
	pthread_cleanup_pop(1);
	return NULL;
}

static void *put_off(void *argument)
{
	int state;

	pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, &state);
	sem_post(&ready);
	sem_wait((sem_t *)argument);
	add(&cleaned, 1000);
	pthread_setcancelstate(state, NULL);
	pthread_testcancel();
	add(&cleaned, 50000);
	return NULL;
}

static void cancel(void)
{
	void *(*const waits[])(void *) = { wait_in_read, wait_in_condition, wait_nowhere, put_off };
	pthread_t thread;
	void *result;
	sem_t go;
	int i, canceled = 0;

	sem_init(&go, 0, 0);
	sem_init(&ready, 0, 0);
	if (pipe(fds))
		exit(1);
	for (i = 0; i < 4; i++) {
		CHECK(pthread_create(&thread, NULL, waits[i], &go));
		sem_wait(&ready);
		if (i & 1)
			usleep(20000);
		CHECK(pthread_cancel(thread));
		sem_post(&go);
		CHECK(pthread_join(thread, &result));
		canceled += result == PTHREAD_CANCELED;
		if (i == 1)
			pthread_mutex_unlock(&lock);
	}
	printf("threads: %d of 4 canceled, cleaned up %d\n", canceled, load(&cleaned));
}

/* Another thread forks; the child has that one thread. And starts a program. */
static void *fork_here(void *argument)
{
	int status = -1;
	pid_t pid;

	own = 20;
	pid = fork();
	if (pid == 0) {
		pthread_t thread;
		void *result = NULL;

		own++;
		counter = -1;
		if (pthread_create(&thread, NULL, square, (void *)5) ||
		    pthread_join(thread, &result))
			_exit(1);
		_exit(own + (int)(long)result);
	}
	if (waitpid(pid, &status, 0) != pid)
		return NULL;
	*(int *)argument = WEXITSTATUS(status);
	return (void *)(long)own;
}

static void forks(void)
{
	pthread_t spinner, thread;
	void *result;
	int status = 0;
	long before = counter;

	CHECK(pthread_create(&spinner, NULL, wait_nowhere, NULL));
	sem_wait(&ready);
	CHECK(pthread_create(&thread, NULL, fork_here, &status));
	CHECK(pthread_join(thread, &result));
	CHECK(pthread_cancel(spinner));
	CHECK(pthread_join(spinner, NULL));
	printf("threads: a child of a thread exited with %d, the thread has %ld, the count is %s\n",
	       status, (long)result, counter == before ? "as it was" : "changed");
}

/* The process ends while another thread runs, and another waits. */
static void *sleep_long(void *argument)
{
	(void)argument;
	sem_post(&ready);
	pause();
	return NULL;
}

static void ending(void)
{
	pthread_t thread;
	int status = -1;
	pid_t pid;

	fflush(stdout);
	pid = fork();
	if (pid == 0) {
		sem_init(&ready, 0, 0);
		CHECK(pthread_create(&thread, NULL, sleep_long, NULL));
		CHECK(pthread_create(&thread, NULL, wait_nowhere, NULL));
		sem_wait(&ready);
		sem_wait(&ready);
		_exit(9);
	}
	waitpid(pid, &status, 0);
	printf("threads: a process with three threads exited with %d\n", WEXITSTATUS(status));
	fflush(stdout);
	pid = fork();
	if (pid == 0) {
		sem_init(&ready, 0, 0);
		CHECK(pthread_create(&thread, NULL, sleep_long, NULL));
		sem_wait(&ready);
		CHECK(pthread_kill(thread, SIGTERM));
		for (;;) {
		}
	}
	waitpid(pid, &status, 0);
	printf("threads: one that a thread's signal ended: %d\n", WTERMSIG(status));
}

static const struct {
	const char *name;
	void (*run)(void);
} parts[] = {
	{ "join", join }, { "mutex", mutex }, { "condition", condition },
	{ "local", local }, { "detach", detach }, { "memory", memory },
	{ "rwlock", rwlock }, { "signals", signals }, { "cancel", cancel },
	{ "forks", forks }, { "ending", ending },
};

int main(int argc, char **argv)
{
	size_t i;
	int j, wanted;

	for (i = 0; i < sizeof(parts) / sizeof(*parts); i++) {
		wanted = argc < 2;
		for (j = 1; j < argc; j++)
			wanted |= !strcmp(argv[j], parts[i].name);
		if (wanted)
			parts[i].run();
	}
	printf("threads: done\n");
	return 0;
}
