// SPDX-License-Identifier: MIT
/*
 * A virtual machine of one page: the guest starts in 16-bit mode, writes a
 * line to port 0x3f8, and halts. The same source is compiled for the host
 * and for the Linux in the image (tools/kvm/run.sh), and both have to print
 * the same.
 *
 *   kvm            the guest's line, and what a program must not be able to do
 *   kvm exits N    N exits of a guest that does nothing else, for timing
 *   kvm spin       a guest that never stops, until an alarm does
 *   kvm events     writes of the guest that only make an eventfd count; the
 *                  Linux in the image needs CONFIG_EVENTFD for it
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/kvm.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

_Static_assert(sizeof(struct kvm_regs) == 144, "struct kvm_regs");
_Static_assert(sizeof(struct kvm_sregs) == 312, "struct kvm_sregs");
_Static_assert(__builtin_offsetof(struct kvm_run, io.data_offset) == 40, "struct kvm_run");

static int kvm, vm, vcpu;
static struct kvm_run *run;

static void stop(const char *what)
{
	printf("kvm: %s: %s\n", what, strerror(errno));
	exit(1);
}

static void *pages(size_t size)
{
	void *memory = mmap(0, size, PROT_READ | PROT_WRITE,
			    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	if (memory == MAP_FAILED)
		stop("mmap");
	return memory;
}

static int set_memory(int slot, unsigned long long guest, void *from, unsigned long long size)
{
	struct kvm_userspace_memory_region region = {
		.slot = slot,
		.guest_phys_addr = guest,
		.memory_size = size,
		.userspace_addr = (unsigned long)from,
	};

	return ioctl(vm, KVM_SET_USER_MEMORY_REGION, &region);
}

/* A machine with its memory at @guest and one processor about to run @at. */
static void make(unsigned long long guest, void *memory, size_t size, unsigned at)
{
	struct kvm_sregs sregs;
	struct kvm_regs regs = { .rip = at, .rflags = 2 };
	int map_size;

	kvm = open("/dev/kvm", O_RDWR | O_CLOEXEC);
	if (kvm < 0)
		stop("open /dev/kvm");
	if (ioctl(kvm, KVM_GET_API_VERSION, 0) != KVM_API_VERSION)
		stop("KVM_GET_API_VERSION");
	vm = ioctl(kvm, KVM_CREATE_VM, 0);
	if (vm < 0)
		stop("KVM_CREATE_VM");
	if (set_memory(0, guest, memory, size))
		stop("KVM_SET_USER_MEMORY_REGION");
	vcpu = ioctl(vm, KVM_CREATE_VCPU, 0);
	if (vcpu < 0)
		stop("KVM_CREATE_VCPU");
	map_size = ioctl(kvm, KVM_GET_VCPU_MMAP_SIZE, 0);
	if (map_size < (int)sizeof(*run))
		stop("KVM_GET_VCPU_MMAP_SIZE");
	run = mmap(0, map_size, PROT_READ | PROT_WRITE, MAP_SHARED, vcpu, 0);
	if (run == MAP_FAILED)
		stop("mmap of a processor");
	if (ioctl(vcpu, KVM_GET_SREGS, &sregs))
		stop("KVM_GET_SREGS");
	sregs.cs.base = 0;
	sregs.cs.selector = 0;
	if (ioctl(vcpu, KVM_SET_SREGS, &sregs))
		stop("KVM_SET_SREGS");
	if (ioctl(vcpu, KVM_SET_REGS, &regs))
		stop("KVM_SET_REGS");
}

/* What the guest wrote, when it stopped because it wrote one byte to @port. */
static int written_to(int port)
{
	if (run->exit_reason != KVM_EXIT_IO || run->io.direction != KVM_EXIT_IO_OUT ||
	    run->io.port != port || run->io.size != 1)
		return -1;
	return ((unsigned char *)run)[run->io.data_offset];
}

static int hello(void)
{
	/* mov dx, 0x3f8; mov si, text; cld; next: lodsb; or al, al; jz end;
	   out dx, al; jmp next; end: hlt; nop; text: */
	static const unsigned char code[] =
		"\xba\xf8\x03\xbe\x11\x10\xfc\xac\x08\xc0\x74\x03\xee\xeb\xf8\xf4\x90"
		"Hello from a guest on the real CPU\n";
	unsigned char *memory = pages(4096);
	struct kvm_regs regs;
	int exits = 0, byte, status;
	pid_t child;

	memcpy(memory, code, sizeof(code));
	make(0x1000, memory, 4096, 0x1000);
	for (;;) {
		if (ioctl(vcpu, KVM_RUN, 0))
			stop("KVM_RUN");
		exits++;
		byte = written_to(0x3f8);
		if (byte < 0)
			break;
		putchar(byte);
		/* More memory in the middle of it: the guest goes on. */
		if (exits == 5)
			memset(pages(1 << 20), 1, 1 << 20);
	}
	if (ioctl(vcpu, KVM_GET_REGS, &regs))
		stop("KVM_GET_REGS");
	printf("kvm: exit reason %u after %d exits, rip 0x%llx\n",
	       run->exit_reason, exits, regs.rip);

	fflush(stdout);
	child = fork();
	if (!child) {
		status = ioctl(vcpu, KVM_RUN, 0);
		/* The two C libraries have different words for an error. */
		printf("kvm: a child of fork: %s\n", !status ? "it ran" :
		       errno == EIO ? "EIO" : "another error");
		fflush(stdout);
		_exit(0);
	}
	waitpid(child, &status, 0);

	/*
	 * A range that does not belong to the program. A real host finds that
	 * out when the guest uses it, the image at once, because there every
	 * address is one of its own memory.
	 */
	if (sizeof(long) == 4) {
		if (!set_memory(1, 0x100000, (void *)0xfffff000ul, 4096) ||
		    !set_memory(1, 0x100000, memory, 1ull << 32))
			printf("kvm: the guest got memory that is not the program's\n");
		else
			printf("kvm: memory outside of the program is refused: %s\n",
			       strerror(errno));
	}
	return 0;
}

static void alarmed(int signal)
{
	(void)signal;
}

static int spin(void)
{
	static const unsigned char code[] = { 0xeb, 0xfe };	/* jmp to itself */
	struct sigaction action = { .sa_handler = alarmed };
	unsigned char *memory = pages(4096);
	int result;

	memcpy(memory, code, sizeof(code));
	make(0x1000, memory, 4096, 0x1000);
	sigaction(SIGALRM, &action, 0);
	alarm(1);
	result = ioctl(vcpu, KVM_RUN, 0);
	printf("kvm: a guest that never stops: %s\n", result ? strerror(errno) : "it stopped");
	return 0;
}

static int count_exits(int count)
{
	static const unsigned char code[] = { 0xee, 0xeb, 0xfd };	/* out dx, al; jmp back */
	unsigned char *memory = pages(4096);
	struct timespec from, to;
	int i;

	memcpy(memory, code, sizeof(code));
	make(0x1000, memory, 4096, 0x1000);
	clock_gettime(CLOCK_MONOTONIC, &from);
	for (i = 0; i < count; i++)
		if (ioctl(vcpu, KVM_RUN, 0) || run->exit_reason != KVM_EXIT_IO)
			stop("KVM_RUN");
	clock_gettime(CLOCK_MONOTONIC, &to);
	printf("kvm: %d exits, %lld ns each\n", count,
	       ((to.tv_sec - from.tv_sec) * 1000000000LL + to.tv_nsec - from.tv_nsec) / count);
	return 0;
}

static int wait_for(int event, int port, int len, int flags, int data)
{
	struct kvm_ioeventfd args = {
		.addr = port,
		.len = len,
		.fd = event,
		.flags = KVM_IOEVENTFD_FLAG_PIO | flags,
		.datamatch = data,
	};

	return ioctl(vm, KVM_IOEVENTFD, &args) ? errno : 0;
}

static int events(void)
{
	/* mov dx, 0x3f8; out dx, al three times; inc dx; mov al, 7;
	   out dx, al; mov al, 8; out dx, al; hlt */
	static const unsigned char code[] = {
		0xba, 0xf8, 0x03, 0xee, 0xee, 0xee, 0x42, 0xb0, 0x07, 0xee,
		0xb0, 0x08, 0xee, 0xf4
	};
	unsigned char *memory = pages(4096);
	unsigned long long any = 0, seven = 0;
	int first = eventfd(0, EFD_NONBLOCK), second = eventfd(0, EFD_NONBLOCK), exits = 0;

	if (first < 0 || second < 0)
		stop("eventfd");
	memcpy(memory, code, sizeof(code));
	make(0x1000, memory, 4096, 0x1000);
	if (wait_for(first, 0x3f8, 1, 0, 0) ||
	    wait_for(second, 0x3f9, 1, KVM_IOEVENTFD_FLAG_DATAMATCH, 7))
		stop("KVM_IOEVENTFD");
	printf("kvm: the same again: %s\n",
	       wait_for(second, 0x3f8, 1, 0, 0) == EEXIST ? "EEXIST" : "another answer");
	for (;;) {
		if (ioctl(vcpu, KVM_RUN, 0))
			stop("KVM_RUN");
		exits++;
		if (run->exit_reason != KVM_EXIT_IO)
			break;
		printf("kvm: the program sees %d written to port 0x%x\n",
		       written_to(run->io.port), run->io.port);
	}
	if (read(first, &any, sizeof(any)) < 0 || read(second, &seven, sizeof(seven)) < 0)
		printf("kvm: an eventfd did not count\n");
	printf("kvm: %d exits, one eventfd counted %llu and one %llu\n", exits, any, seven);
	any = wait_for(first, 0x3f8, 1, KVM_IOEVENTFD_FLAG_DEASSIGN, 0);
	seven = wait_for(first, 0x3f8, 1, KVM_IOEVENTFD_FLAG_DEASSIGN, 0);
	printf("kvm: taken away: %s, and again: %s\n", any ? "no" : "yes",
	       seven == ENOENT ? "ENOENT" : "another answer");
	return 0;
}

int main(int argc, char **argv)
{
	if (argc == 2 && !strcmp(argv[1], "events"))
		return events();
	if (argc == 3 && !strcmp(argv[1], "exits"))
		return count_exits(atoi(argv[2]));
	if (argc == 2 && !strcmp(argv[1], "spin"))
		return spin();
	return hello();
}
