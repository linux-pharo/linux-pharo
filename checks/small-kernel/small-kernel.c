// SPDX-License-Identifier: MIT
/*
 * The small kernel: see small-kernel.h. One CPU, no memory management, no
 * user space. Task 0 is the task the program starts in; it becomes the idle
 * task. The others take turns in the order of their slots.
 */
#include "small-kernel.h"

static struct task tasks[NR_TASKS] = { { .state = TASK_RUNNABLE } };
struct task *current = &tasks[0];
static struct task *last;		/* the task that ran before current */
static void (*irq_handlers[NR_IRQS])(unsigned int irq);
static int irq_depth;
static unsigned long long timer_period, timer_deadline;
static void (*timer_tick)(unsigned long long late_ns);

volatile unsigned long jiffies;
volatile int need_resched;
int preempt_at_irq_exit;		/* switch tasks on the way out of an interrupt */
int exit_code;				/* what kernel_run halts with */
unsigned long nr_switches;
unsigned long nr_idle;
#ifdef IRQ_FLAG_IN_MEMORY
unsigned long irqs_enabled;
#endif

/* Tasks */

/* What a task does first after it was switched to: clear up after the one before. */
static void finish_switch(void)
{
	if (last->state == TASK_DEAD) {
		pharo_host_task_free(last->thread.host);
		last->state = TASK_UNUSED;
	}
}

static void switch_to(struct task *prev, struct task *next)
{
	last = prev;
	current = next;
	nr_switches++;
	pharo_host_task_switch(prev->thread.host, next->thread.host);
	/* Some task switched back to prev. current is prev again. */
	finish_switch();
}

/* The next runnable task after current, in slot order; task 0 only when there is no other. */
static struct task *pick_next(void)
{
	int i, slot = current->id;

	for (i = 0; i < NR_TASKS - 1; i++) {
		slot = slot % (NR_TASKS - 1) + 1;	/* 1 .. NR_TASKS-1, after current */
		if (tasks[slot].state == TASK_RUNNABLE)
			return &tasks[slot];
	}
	return &tasks[0];
}

void schedule(void)
{
	unsigned long flags = local_irq_save();
	struct task *prev = current, *next = pick_next();

	need_resched = 0;
	if (next == &tasks[0] && prev->state == TASK_RUNNABLE)
		next = prev;			/* nobody else: keep running */
	if (next != prev)
		switch_to(prev, next);
	local_irq_restore(flags);
}

/* Where a new task starts. The image calls this in the task's own process. */
static void task_entry(void *arg)
{
	struct task *task = arg;

	finish_switch();
	local_irq_enable();
	task->fn(task->arg);
	task_exit();
}

struct task *task_create(void (*fn)(void *), void *arg)
{
	unsigned long flags = local_irq_save();
	struct task *task = 0;
	int i;

	for (i = 1; i < NR_TASKS && !task; i++)
		if (tasks[i].state == TASK_UNUSED)
			task = &tasks[i];
	if (!task)
		pharo_host_panic("small kernel: out of tasks");
	task->id = task - tasks;
	task->fn = fn;
	task->arg = arg;
	task->wake_tick = 0;
	task->thread.host = pharo_host_task_create(task_entry, task,
			(unsigned long)(task->stack + STACK_WORDS));
	task->state = TASK_RUNNABLE;
	local_irq_restore(flags);
	return task;
}

void task_exit(void)
{
	local_irq_disable();
	current->state = TASK_DEAD;
	schedule();
	pharo_host_panic("small kernel: a dead task runs");
}

void task_wake(struct task *task)
{
	unsigned long flags = local_irq_save();

	if (task->state == TASK_SLEEPING) {
		task->state = TASK_RUNNABLE;
		task->wake_tick = 0;
		need_resched = 1;
	}
	local_irq_restore(flags);
}

void task_sleep(void)
{
	unsigned long flags = local_irq_save();

	current->state = TASK_SLEEPING;
	schedule();
	local_irq_restore(flags);
}

void sleep_ticks(unsigned long ticks)
{
	unsigned long flags = local_irq_save();

	current->wake_tick = jiffies + ticks;
	task_sleep();
	local_irq_restore(flags);
}

/* Interrupts */

void request_irq(unsigned int irq, void (*handler)(unsigned int irq))
{
	irq_handlers[irq] = handler;
}

/* The image calls this with interrupts disabled, once for each pending interrupt. */
void pharo_do_irq(unsigned int irq)
{
	irq_depth++;
	if (irq < NR_IRQS && irq_handlers[irq])
		irq_handlers[irq](irq);
	irq_depth--;
	if (!irq_depth && need_resched && preempt_at_irq_exit)
		schedule();
}

#ifdef IRQ_FLAG_IN_MEMORY
void run_pending_irqs(void)
{
	unsigned long pending;
	unsigned int irq;

	irqs_enabled = 0;
	while ((pending = pharo_host_irq_take()))
		for (irq = 0; irq < NR_IRQS; irq++)
			if (pending & (1UL << irq))
				pharo_do_irq(irq);
}
#endif

/* The timer: a tick every period, counted from the first deadline and not from when the last one came. */

static void timer_interrupt(unsigned int irq)
{
	unsigned long long now = pharo_host_clock_ns();
	unsigned long long late = now - timer_deadline;
	int i;

	jiffies++;
	for (i = 1; i < NR_TASKS; i++)
		if (tasks[i].state == TASK_SLEEPING && tasks[i].wake_tick &&
		    (long)(jiffies - tasks[i].wake_tick) >= 0)
			task_wake(&tasks[i]);
	do
		timer_deadline += timer_period;
	while (timer_deadline <= now);
	pharo_host_timer_arm(timer_deadline - now);
	if (timer_tick)
		timer_tick(late);
}

void timer_start(unsigned long long period_ns, void (*tick)(unsigned long long late_ns))
{
	timer_period = period_ns;
	timer_tick = tick;
	timer_deadline = pharo_host_clock_ns() + period_ns;
	request_irq(PHARO_IRQ_TIMER, timer_interrupt);
	pharo_host_timer_arm(period_ns);
}

/* The idle loop. The task that calls this is task 0. It halts when no other task is left. */

void kernel_run(void)
{
	int i, alive, runnable;

	for (;;) {
		local_irq_disable();
		alive = runnable = 0;
		for (i = 1; i < NR_TASKS; i++) {
			alive += tasks[i].state != TASK_UNUSED;
			runnable += tasks[i].state == TASK_RUNNABLE;
		}
		if (!alive) {
			pharo_host_timer_cancel();
			pharo_host_halt(exit_code);
		}
		if (!runnable) {
			nr_idle++;
			pharo_host_idle();
		}
		local_irq_enable();		/* what is pending runs here */
		schedule();
	}
}
