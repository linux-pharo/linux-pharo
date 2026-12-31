/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * The kernel's build system computes this offset into struct rq from
 * kernel/sched/rq-offsets.c. Without an architecture there is no scheduler to
 * compile, so it is a placeholder: nothing compiled here runs the inline
 * function of <linux/sched.h> that uses it.
 */
#ifndef __RQ_OFFSETS_H__
#define __RQ_OFFSETS_H__

#define RQ_nr_pinned 0

#endif
