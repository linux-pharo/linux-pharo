// SPDX-License-Identifier: GPL-2.0
/*
 * The two things of an x86 processor that kvmtool uses directly and the
 * machine in the image does not have: cpuid and mfence.
 */
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>

#include <linux/kvm.h>

#include "kvm/barrier.h"
#include "kvm/cpufeature.h"

static int kvm_device(void)
{
	static int fd = -1;

	if (fd < 0)
		fd = open("/dev/kvm", O_RDWR | O_CLOEXEC);
	return fd;
}

/*
 * What the host's KVM can give a guest stands for what the processor is.
 * The vendor is the processor's own. kvmtool looks for the virtualization
 * of the vendor, which a guest is not always offered: a /dev/kvm that
 * opens says that the processor has it.
 */
void host_cpuid(struct cpuid_regs *regs)
{
	static struct kvm_cpuid2 *known;
	__u32 leaf = regs->eax, index = regs->ecx, i;

	if (!known) {
		known = calloc(1, sizeof(*known) + 256 * sizeof(known->entries[0]));
		if (!known)
			abort();
		known->nent = 256;
		if (ioctl(kvm_device(), KVM_GET_SUPPORTED_CPUID, known) < 0)
			known->nent = 0;
	}
	memset(regs, 0, sizeof(*regs));
	for (i = 0; i < known->nent; i++) {
		struct kvm_cpuid_entry2 *entry = &known->entries[i];

		if (entry->function != leaf ||
		    ((entry->flags & KVM_CPUID_FLAG_SIGNIFCANT_INDEX) &&
		     entry->index != index))
			continue;
		regs->eax = entry->eax;
		regs->ebx = entry->ebx;
		regs->ecx = entry->ecx;
		regs->edx = entry->edx;
		break;
	}
	if (!known->nent)
		return;
	if (leaf == 1)
		regs->ecx |= 1u << KVM__X86_FEATURE_VMX;
	if (leaf == 0x80000001)
		regs->ecx |= 1u << KVM__X86_FEATURE_SVM;
}

/*
 * A request that the host's KVM answers is made by a thread of the host.
 * Handing it over and back orders everything before it and after it.
 */
void pharo_mb(void)
{
	ioctl(kvm_device(), KVM_GET_API_VERSION, 0);
}
