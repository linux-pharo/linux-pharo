// SPDX-License-Identifier: MIT
/*
 * What the tests run on the small kernel. Every scenario_* function is an
 * entry point: the test starts the machine with it, the scenario sets
 * tasks up and ends in a halt. The halt code is the number of things that
 * went wrong, so 0 is a pass. Numbers a test wants to look at afterwards
 * are left in results[] and samples[], which it reads with result() and
 * sample().
 */
#include "small-kernel.h"

#define NR_RESULTS	16
#define NR_SAMPLES	8192

static unsigned long results[NR_RESULTS];
static unsigned int samples[NR_SAMPLES];
static unsigned long nr_samples;
static int errors;

/* Answered by the test's own machine class. */
unsigned long test_restart_count(void);	/* how often the program was restarted */
void test_unwind(int code) __attribute__((noreturn));	/* drop this task's calls; halt with code from its bottom */
void test_user_code(int on);		/* this task runs user code from now on, or the kernel's again */
void test_long_primitive(void);		/* something the image cannot be interrupted in */
unsigned long test_wait(unsigned long ms, int in_user_code);	/* wait in the image; 1 when the wait ended early */

unsigned long result(unsigned int index) { return results[index]; }
unsigned long sample(unsigned int index) { return samples[index]; }
unsigned long sample_count(void) { return nr_samples; }
unsigned long switches(void) { return nr_switches; }

static void expect(int condition)
{
	if (!condition)
		errors++;
}

static void add_sample(unsigned long long value)
{
	if (nr_samples < NR_SAMPLES)
		samples[nr_samples++] = value > 0xffffffffULL ? 0xffffffffU : (unsigned int)value;
}

static void finish(void)
{
	results[0] = nr_switches;
	results[1] = nr_idle;
	results[2] = jiffies;
	exit_code = errors;
}

/* Something on the C stack whose address is taken, so that it lives in linear memory. */
static __attribute__((noinline)) void fill(volatile unsigned long *words, unsigned long value)
{
	int i;

	for (i = 0; i < 4; i++)
		words[i] = value + i;
}

static __attribute__((noinline)) int filled(volatile unsigned long *words, unsigned long value)
{
	int i, same = 1;

	for (i = 0; i < 4; i++)
		same &= words[i] == value + i;
	return same;
}

/*
 * Taking turns. Each task checks that the turn is its own, hands it to the
 * next and calls schedule(), rounds times. A task that ran out of turn, or
 * found another task's values on its stack, counts an error.
 */
static unsigned long turn, nr_turn_tasks, rounds_each;

static void turn_task(void *arg)
{
	unsigned long me = (unsigned long)arg, i;
	volatile unsigned long local[4];

	for (i = 0; i < rounds_each; i++) {
		fill(local, me * 1000003 + i);
		expect(turn == me);
		turn = me % nr_turn_tasks + 1;
		schedule();
		expect(filled(local, me * 1000003 + i));
	}
	if (me == nr_turn_tasks)
		finish();
}

void scenario_turns(unsigned long tasks, unsigned long rounds)
{
	unsigned long i;

	nr_turn_tasks = tasks;
	rounds_each = rounds;
	turn = 1;
	for (i = 1; i <= tasks; i++)
		task_create(turn_task, (void *)i);
	kernel_run();
}

/* Disabling interrupts. Runs in task 0, without any other task. */
static unsigned long handled[NR_IRQS], handled_order[4], nr_handled, handler_flags;

static void counting_handler(unsigned int irq)
{
	handled[irq]++;
	if (nr_handled < 4)
		handled_order[nr_handled] = irq;
	nr_handled++;
	handler_flags |= irqs_flags();
}

static void timer_once(unsigned int irq)
{
	handled[irq]++;
	results[4] = pharo_host_clock_ns();
}

void scenario_irq_mask(unsigned long repeats)
{
	unsigned long outer, inner, i;
	unsigned long long start;

	request_irq(1, counting_handler);
	request_irq(2, counting_handler);
	expect(irqs_flags() == 0);		/* a machine starts with interrupts disabled */

	local_irq_enable();
	pharo_host_irq_raise(1);		/* raised while enabled */
	local_irq_enable();
	expect(handled[1] == 1);

	outer = local_irq_save();
	expect(outer == 1 && irqs_flags() == 0);
	pharo_host_irq_raise(1);
	expect(handled[1] == 1);		/* not delivered while disabled */
	inner = local_irq_save();
	expect(inner == 0);
	pharo_host_irq_raise(1);		/* pending already: changes nothing */
	local_irq_restore(inner);		/* back to disabled: still nothing */
	expect(handled[1] == 1);
	local_irq_restore(outer);		/* enabled: delivered here, once */
	expect(handled[1] == 2);

	local_irq_disable();
	nr_handled = 0;
	pharo_host_irq_raise(2);
	pharo_host_irq_raise(1);
	local_irq_enable();			/* both, the lower number first */
	expect(nr_handled == 2 && handled_order[0] == 1 && handled_order[1] == 2);
	expect(handler_flags == 0);		/* handlers ran with interrupts disabled */
	expect(irqs_flags() == 1);

	for (i = 0; i < repeats; i++) {		/* none is lost */
		local_irq_disable();
		pharo_host_irq_raise(1);
		local_irq_enable();
	}
	expect(handled[1] == 3 + repeats);

	/* The timer fires while interrupts are disabled, and arrives when they are enabled. */
	request_irq(PHARO_IRQ_TIMER, timer_once);
	local_irq_disable();
	start = pharo_host_clock_ns();
	pharo_host_timer_arm(1000000);
	while (pharo_host_clock_ns() - start < 20000000)
		;
	expect(handled[PHARO_IRQ_TIMER] == 0);
	results[3] = pharo_host_clock_ns();
	local_irq_enable();
	expect(handled[PHARO_IRQ_TIMER] == 1);
	expect(results[4] >= results[3]);
	results[5] = handled[1];
	pharo_host_halt(errors);
}

/*
 * Sleeping. A timer ticks every period_ns; each of tasks sleeps one tick at
 * a time, ticks times. Between ticks nothing is runnable and the machine
 * idles. samples[] gets how late each tick came, in nanoseconds.
 */
static unsigned long sleeps_each;
static unsigned long long started_at;

static void late_tick(unsigned long long late_ns)
{
	add_sample(late_ns);
}

static void sleeper(void *arg)
{
	unsigned long i, before;

	for (i = 0; i < sleeps_each; i++) {
		before = jiffies;
		sleep_ticks(1);
		expect(jiffies != before);
	}
	results[6]++;				/* sleepers that finished */
	results[7] = (unsigned long)((pharo_host_clock_ns() - started_at) / 1000);
	finish();
}

void scenario_sleepers(unsigned long period_ns, unsigned long ticks, unsigned long tasks)
{
	unsigned long i;

	sleeps_each = ticks;
	started_at = pharo_host_clock_ns();
	timer_start(period_ns, late_tick);
	for (i = 0; i < tasks; i++)
		task_create(sleeper, 0);
	kernel_run();
}

/*
 * A wakeup and a switch from inside an interrupt. One task computes and
 * never calls schedule(); it only passes a point where interrupts are
 * enabled again. The other sleeps one tick at a time. The timer interrupt
 * wakes the sleeper, and on the way out of the interrupt the kernel
 * switches to it, in the middle of the first task's loop.
 */
static volatile unsigned long woken_runs;
static unsigned long busy_loops;

static void busy_task(void *arg)
{
	unsigned long wanted = (unsigned long)arg;

	while (woken_runs < wanted && busy_loops < 2000000000UL) {
		busy_loops++;
		local_irq_restore(local_irq_save());
	}
	expect(woken_runs == wanted);
	results[8] = busy_loops;
	finish();
}

static void woken_task(void *arg)
{
	unsigned long wanted = (unsigned long)arg, seen = 0;

	while (woken_runs < wanted) {
		sleep_ticks(1);
		expect(busy_loops > seen);	/* the other task ran in between */
		seen = busy_loops;
		woken_runs++;
	}
}

void scenario_preempt(unsigned long period_ns, unsigned long wakeups)
{
	preempt_at_irq_exit = 1;
	timer_start(period_ns, 0);
	task_create(woken_task, (void *)wakeups);
	task_create(busy_task, (void *)wakeups);
	kernel_run();
}

/*
 * User code: a loop that never enters the kernel, the way a program
 * computes between two system calls. Nothing in it enables interrupts, so
 * the image has to bring the timer interrupt into it. It does that by
 * calling user_interrupt() on top of the loop, in this task. The other
 * task sleeps one tick at a time and can only run when that call switches
 * to it.
 *
 * what: 0 the loop alone; 1 with a call in it during which the image
 * cannot switch processes; 2 with a wait in the image that says it leaves
 * user code; 3 one long wait that does not say so, then the loop alone.
 */
static unsigned long user_loops, user_interrupts, early_waits;

/* The image calls this, through the test's machine class, when an interrupt is pending. */
void user_interrupt(void)
{
	user_interrupts++;
	local_irq_restore(local_irq_save());	/* what is pending runs here */
	if (need_resched)
		schedule();
}

struct user_task_args {
	unsigned long wanted;
	unsigned long what;
};

static void user_task(void *arg)
{
	struct user_task_args *args = arg;

	local_irq_enable();
	test_user_code(1);
	if (args->what == 3)
		early_waits += test_wait(30, 1);
	while (woken_runs < args->wanted && user_loops < 2000000000UL) {
		user_loops++;
		if (args->what == 1)
			test_long_primitive();
		if (args->what == 2)
			early_waits += test_wait(3, 0);
	}
	test_user_code(0);
	expect(woken_runs == args->wanted);
	expect(user_interrupts > 0);
	expect(early_waits == 0);
	results[8] = user_loops;
	results[10] = user_interrupts;
	results[11] = early_waits;
	finish();
}

static void woken_by_user_interrupt(void *arg)
{
	unsigned long wanted = (unsigned long)arg;

	while (woken_runs < wanted) {
		sleep_ticks(1);
		woken_runs++;
	}
}

void scenario_user_loop(unsigned long period_ns, unsigned long wakeups, unsigned long what)
{
	static struct user_task_args args;

	args.wanted = wakeups;
	args.what = what;
	timer_start(period_ns, 0);
	task_create(woken_by_user_interrupt, (void *)wakeups);
	task_create(user_task, &args);
	kernel_run();
}

/*
 * How late the timer interrupt comes while the kernel computes with
 * interrupts enabled. With poll, the loop passes a point where interrupts
 * are enabled again; without, it only jumps backwards. Gives up after ten
 * times the expected duration.
 */
void scenario_busy(unsigned long period_ns, unsigned long ticks, unsigned long poll)
{
	unsigned long long start = pharo_host_clock_ns();
	unsigned long long limit = (unsigned long long)period_ns * ticks * 10;
	unsigned long loops = 0;

	timer_start(period_ns, late_tick);
	local_irq_enable();
	while (jiffies < ticks) {
		if (poll)
			local_irq_restore(local_irq_save());
		if ((++loops & 1023) == 0 && pharo_host_clock_ns() - start > limit)
			break;
	}
	local_irq_disable();
	pharo_host_timer_cancel();
	expect(jiffies >= ticks);
	results[8] = loops;
	finish();
	pharo_host_halt(errors);
}

/* Tasks that end. Each is created, runs, exits and has its slot used again. */
static unsigned long nr_exited;

static void short_task(void *arg)
{
	volatile unsigned long local[4];

	fill(local, (unsigned long)arg);
	nr_exited += filled(local, (unsigned long)arg);
}

static void spawner(void *arg)
{
	unsigned long count = (unsigned long)arg, i;

	for (i = 0; i < count; i++) {
		task_create(short_task, (void *)i);
		if (i % 7 == 6)
			schedule();		/* let seven of them run and end */
	}
	schedule();
	expect(nr_exited == count);
	results[9] = nr_exited;
	finish();
}

void scenario_exits(unsigned long count)
{
	task_create(spawner, (void *)count);
	kernel_run();
}

/* Stopping. */

void scenario_halt(int code)
{
	pharo_host_halt(code);
}

void scenario_panic(void)
{
	pharo_host_panic("small kernel: scenario_panic");
}

static unsigned long written_before_restart;

/*
 * A restart puts all of the linear memory back, not only the variables:
 * a word far below this function's frame, where no variable lives and
 * nothing else has written, is zero again as well.
 */
void scenario_restart(unsigned long restarts)
{
	volatile unsigned long here[4];
	volatile unsigned long *unused = (volatile unsigned long *)((unsigned long)here - 16384);

	fill(here, 1);
	expect(written_before_restart == 0);	/* memory is as it was at the start */
	written_before_restart = 1;
	expect(*unused == 0);
	*unused = 1;
	if (test_restart_count() < restarts)
		pharo_host_restart();
	pharo_host_halt(errors + 10 * (int)test_restart_count());
}

void scenario_returns(void)
{
}

/* A task that is some calls deep, with things on its C stack, has its calls dropped. */
static __attribute__((noinline)) void unwind_deep(unsigned long depth)
{
	volatile unsigned long local[4];

	fill(local, depth);
	if (depth)
		unwind_deep(depth - 1);
	else
		test_unwind(5);
	expect(filled(local, depth));
}

static void unwinding_task(void *arg)
{
	unwind_deep(20);
}

void scenario_unwind(void)
{
	task_create(unwinding_task, 0);
	kernel_run();
}

/* A task whose function calls something nothing defines: the error must reach whoever started the machine. */
void nothing_defines_this(void);

static void broken_task(void *arg)
{
	nothing_defines_this();
}

void scenario_task_error(void)
{
	task_create(broken_task, 0);
	kernel_run();
}

/* Measurements: each does one thing count times; the caller takes the time. */

static void yielder(void *arg)
{
	unsigned long count = (unsigned long)arg, i;

	for (i = 0; i < count; i++)
		schedule();
}

void bench_switch(unsigned long count)
{
	task_create(yielder, (void *)(count / 2));
	task_create(yielder, (void *)(count / 2));
	kernel_run();
}

unsigned long bench_empty(unsigned long count)
{
	unsigned long i, x = 1;

	for (i = 0; i < count; i++)
		x = x * 31 + i;
	return x;
}

unsigned long bench_irq_flags(unsigned long count)	/* save and restore, nothing pending */
{
	unsigned long i, x = 1, flags;

	for (i = 0; i < count; i++) {
		flags = local_irq_save();
		x = x * 31 + i;
		local_irq_restore(flags);
	}
	return x;
}

unsigned long bench_irq_enabled(unsigned long count)	/* the same with interrupts enabled around it */
{
	unsigned long x;

	local_irq_enable();
	x = bench_irq_flags(count);
	local_irq_disable();
	return x;
}

static void quiet_handler(unsigned int irq)
{
	handled[irq]++;
}

unsigned long bench_irq_deliver(unsigned long count)	/* raise, then enable: one handler call each */
{
	unsigned long i;

	request_irq(1, quiet_handler);
	for (i = 0; i < count; i++) {
		local_irq_disable();
		pharo_host_irq_raise(1);
		local_irq_enable();
	}
	local_irq_disable();
	return handled[1];
}

unsigned long bench_clock(unsigned long count)
{
	unsigned long i;
	unsigned long long x = 0;

	for (i = 0; i < count; i++)
		x += pharo_host_clock_ns();
	return (unsigned long)x;
}

unsigned long bench_timer_arm(unsigned long count)	/* arm further and further away, as a kernel mostly does */
{
	unsigned long i;

	for (i = 0; i < count; i++)
		pharo_host_timer_arm(1000000000ULL + i);
	pharo_host_timer_cancel();
	return count;
}
