/* SPDX-License-Identifier: GPL-2.0-only */
/* The running task is a variable: there is one CPU and no register to keep it in. */
#ifndef _ASM_CURRENT_H
#define _ASM_CURRENT_H

#ifndef __ASSEMBLY__
struct task_struct;
extern struct task_struct *__current_task;

static __always_inline struct task_struct *get_current(void)
{
	return __current_task;
}
#define current get_current()
#endif

#endif
