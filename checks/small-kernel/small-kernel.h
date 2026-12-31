/* SPDX-License-Identifier: MIT */
#ifndef SMALL_KERNEL_H
#define SMALL_KERNEL_H

#include "host.h"

/*
 * A kernel just large enough to ask of its host what Linux asks: tasks
 * that switch, interrupts that can be disabled, a timer, an idle loop and
 * a way to stop. It stands in for Linux while arch/pharo is being written,
 * and none of it is taken from Linux.
 */

#define NR_TASKS	16
#define STACK_WORDS	1024
#define NR_IRQS		32

enum task_state { TASK_UNUSED, TASK_RUNNABLE, TASK_SLEEPING, TASK_DEAD };

struct thread_struct {
	unsigned long host;		/* the image's handle of the task */
};

struct task {
	int id;
	enum task_state state;
	struct thread_struct thread;
	void (*fn)(void *);
	void *arg;
	unsigned long wake_tick;	/* when sleeping in sleep_ticks */
	unsigned long stack[STACK_WORDS];
};

extern struct task *current;
extern volatile unsigned long jiffies;
extern volatile int need_resched;
extern int preempt_at_irq_exit;
extern int exit_code;
extern unsigned long nr_switches;
extern unsigned long nr_idle;

#ifdef IRQ_FLAG_IN_MEMORY
/* The flag lives in the kernel's memory, and the kernel asks for what is pending. */
extern unsigned long irqs_enabled;
void run_pending_irqs(void);
static inline unsigned long local_irq_save(void)
{
	unsigned long flags = irqs_enabled;

	irqs_enabled = 0;
	return flags;
}
static inline void local_irq_restore(unsigned long flags)
{
	if (flags && pharo_host_irq_pending())
		run_pending_irqs();
	irqs_enabled = flags;
}
static inline unsigned long irqs_flags(void) { return irqs_enabled; }
#else
/* The flag lives in the image, which calls pharo_do_irq when it is set again. */
static inline unsigned long local_irq_save(void) { return pharo_host_irq_save(); }
static inline void local_irq_restore(unsigned long flags) { pharo_host_irq_restore(flags); }
static inline unsigned long irqs_flags(void) { return pharo_host_irq_flags(); }
#endif
static inline void local_irq_disable(void) { (void)local_irq_save(); }
static inline void local_irq_enable(void) { local_irq_restore(1); }

struct task *task_create(void (*fn)(void *), void *arg);
void task_exit(void) __attribute__((noreturn));
void task_wake(struct task *task);
void task_sleep(void);			/* until task_wake */
void sleep_ticks(unsigned long ticks);
void schedule(void);
void request_irq(unsigned int irq, void (*handler)(unsigned int irq));
void timer_start(unsigned long long period_ns, void (*tick)(unsigned long long late_ns));
void kernel_run(void) __attribute__((noreturn));

#endif
