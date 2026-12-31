/* SPDX-License-Identifier: MIT */
#ifndef SMALL_KERNEL_HOST_H
#define SMALL_KERNEL_HOST_H

/*
 * What a kernel asks of the Pharo image it runs in. None of these has a
 * body in C: the translator turns a call of one into a message send, and
 * LPMachine (src/LinuxPharo-Machine) answers it. Addresses are offsets into
 * the linear memory. arch/pharo declares the same functions in its own
 * header; this file is written for the small kernel and shares no text
 * with it.
 */

/*
 * Tasks. A task is a process of the image. The task that called the entry
 * function of the program has the handle 0.
 *
 * pharo_host_task_create answers the handle of a new task. Nothing of it
 * runs until a task switches to it; then it calls entry(arg) with the C
 * stack at stack_top. entry must not return.
 *
 * pharo_host_task_switch lets next run and returns when some task switches
 * back to prev. Call it with interrupts disabled.
 *
 * pharo_host_task_free releases a task that will never run again.
 */
unsigned long pharo_host_task_create(void (*entry)(void *), void *arg,
				     unsigned long stack_top);
void pharo_host_task_switch(unsigned long prev, unsigned long next);
void pharo_host_task_free(unsigned long handle);

/*
 * Interrupts. The image keeps the flag that enables them: 1 enabled,
 * 0 disabled. An interrupt that is raised while they are disabled stays
 * pending. Raising a pending interrupt again changes nothing.
 *
 * When pharo_host_irq_restore enables interrupts and some are pending, the
 * image calls pharo_do_irq(irq) for each, lowest number first, with
 * interrupts disabled, and enables them when the last call has returned.
 * pharo_do_irq is the one function the kernel has to define for the image.
 */
unsigned long pharo_host_irq_save(void);	/* disable; answer the flag as it was */
void pharo_host_irq_restore(unsigned long flags);
unsigned long pharo_host_irq_flags(void);
void pharo_host_irq_raise(unsigned int irq);	/* 0 to 31 */
void pharo_do_irq(unsigned int irq);

/*
 * For a kernel that keeps the flag in its own memory instead:
 * pharo_host_irq_pending answers the pending interrupts as a bit mask
 * without clearing them, pharo_host_irq_take answers and clears them.
 */
unsigned long pharo_host_irq_pending(void);
unsigned long pharo_host_irq_take(void);

/*
 * Time. The clock counts nanoseconds from the moment the program was
 * started, never goes back, and does not count the time during which the
 * image was saved and closed. The timer raises interrupt 0 once, when the
 * given time has passed; arming it again replaces what was armed.
 */
#define PHARO_IRQ_TIMER 0
unsigned long long pharo_host_clock_ns(void);
void pharo_host_timer_arm(unsigned long long ns_from_now);
void pharo_host_timer_cancel(void);

/*
 * Wait, without using the CPU, until an interrupt is pending. Call it with
 * interrupts disabled; the interrupt is delivered when they are enabled.
 */
void pharo_host_idle(void);

/*
 * Stopping. None of these returns. Halt hands code to whoever started the
 * program. Panic hands over the message as an error. Restart puts the
 * linear memory back to what it was at the start and calls the entry
 * function again.
 */
void pharo_host_halt(int code) __attribute__((noreturn));
void pharo_host_panic(const char *message) __attribute__((noreturn));
void pharo_host_restart(void) __attribute__((noreturn));

#endif
