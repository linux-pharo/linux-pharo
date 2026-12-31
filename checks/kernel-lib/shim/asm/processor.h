/* SPDX-License-Identifier: GPL-2.0-only */
/* The processor is the Pharo VM: no registers to save, nothing to relax. */
#ifndef _ASM_PROCESSOR_H
#define _ASM_PROCESSOR_H

#include <asm/page.h>

struct task_struct;

struct thread_struct {
	unsigned long placeholder;
};

#define INIT_THREAD { }

#define TASK_SIZE		(0xffffffffUL)
#define STACK_TOP		TASK_SIZE
#define STACK_TOP_MAX		TASK_SIZE

#define cpu_relax()		barrier()
#define task_pt_regs(task)	((struct pt_regs *)0)
#define KSTK_EIP(task)		(0UL)
#define KSTK_ESP(task)		(0UL)

static inline void prefetch(const void *address) { }
static inline void prefetchw(const void *address) { }

#endif
