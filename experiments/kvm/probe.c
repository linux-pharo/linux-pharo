/*
 * Can this machine run a guest with /dev/kvm? Says what each step answers,
 * runs six instructions in 16-bit mode, and prints what the guest wrote to
 * port 0x3f8. x86_64 only past the API version; elsewhere it stops there.
 * SPDX-License-Identifier: MIT
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/kvm.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

static int step(const char *name, int result)
{
	if (result < 0)
		printf("%s: %s\n", name, strerror(errno));
	else
		printf("%s: %d\n", name, result);
	return result;
}

int main(void)
{
	int kvm = step("open /dev/kvm", open("/dev/kvm", O_RDWR | O_CLOEXEC));

	if (kvm < 0)
		return 1;
	step("KVM_GET_API_VERSION", ioctl(kvm, KVM_GET_API_VERSION, 0));
#ifdef __x86_64__
	/* mov dx, 0x3f8; mov al, 'K'; out dx, al; mov al, 10; out dx, al; hlt */
	static const unsigned char code[] = {
		0xba, 0xf8, 0x03, 0xb0, 'K', 0xee, 0xb0, '\n', 0xee, 0xf4,
	};
	int vm = step("KVM_CREATE_VM", ioctl(kvm, KVM_CREATE_VM, 0));
	int size = step("KVM_GET_VCPU_MMAP_SIZE", ioctl(kvm, KVM_GET_VCPU_MMAP_SIZE, 0));
	void *memory = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	struct kvm_userspace_memory_region region = {
		.guest_phys_addr = 0x1000,
		.memory_size = 4096,
		.userspace_addr = (unsigned long)memory,
	};
	struct kvm_sregs sregs;
	struct kvm_regs regs = { .rip = 0x1000, .rflags = 2 };
	struct kvm_run *run;
	int vcpu, exits;

	memcpy(memory, code, sizeof(code));
	if (step("KVM_SET_USER_MEMORY_REGION", ioctl(vm, KVM_SET_USER_MEMORY_REGION, &region)) < 0)
		return 1;
	vcpu = step("KVM_CREATE_VCPU", ioctl(vm, KVM_CREATE_VCPU, 0));
	run = mmap(0, size, PROT_READ | PROT_WRITE, MAP_SHARED, vcpu, 0);
	step("KVM_GET_SREGS", ioctl(vcpu, KVM_GET_SREGS, &sregs));
	sregs.cs.base = 0;
	sregs.cs.selector = 0;
	step("KVM_SET_SREGS", ioctl(vcpu, KVM_SET_SREGS, &sregs));
	step("KVM_SET_REGS", ioctl(vcpu, KVM_SET_REGS, &regs));
	for (exits = 0; exits < 10; exits++) {
		if (ioctl(vcpu, KVM_RUN, 0) < 0)
			return step("KVM_RUN", -1) < 0;
		if (run->exit_reason == KVM_EXIT_HLT) {
			printf("the guest halted after %d exits\n", exits + 1);
			return 0;
		}
		if (run->exit_reason != KVM_EXIT_IO) {
			printf("exit reason %u\n", run->exit_reason);
			return 1;
		}
		putchar(*((char *)run + run->io.data_offset));
	}
	return 1;
#else
	return 0;
#endif
}
