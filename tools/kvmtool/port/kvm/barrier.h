/* SPDX-License-Identifier: GPL-2.0 */
/*
 * In place of kvmtool's x86/include/kvm/barrier.h, which is written in
 * instructions of x86.
 *
 * The program runs on one processor of the machine in the image, but the
 * guest runs at the same time on another one of the host and shares memory
 * with it. The host is an x86_64 (tools/kvmtool/build.sh), which reorders
 * nothing but a store with a later load, and the image makes the program's
 * loads and stores one by one. So only mb() needs more than the compiler's
 * order: a full barrier of the host, which pharo_mb() (port.c) gets.
 */
#ifndef _KVM_BARRIER_H_
#define _KVM_BARRIER_H_

void pharo_mb(void);

#define barrier()	asm volatile("" : : : "memory")
#define mb()		do { barrier(); pharo_mb(); barrier(); } while (0)
#define rmb()		barrier()
#define wmb()		barrier()
#define smp_mb()	mb()
#define smp_rmb()	rmb()
#define smp_wmb()	wmb()

#endif /* _KVM_BARRIER_H_ */
