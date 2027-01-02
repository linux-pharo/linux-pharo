// SPDX-License-Identifier: MIT
/*
 * Start an x86_64 Linux on /dev/kvm: the smallest machine that it boots on.
 * One processor, memory, the interrupt controllers and the timer that KVM
 * has in the kernel, and a serial port, whose output is printed here.
 *
 *   boot BZIMAGE [MEGABYTES [COMMAND LINE]]
 *
 * Like kvm.c it is compiled for the host and for the Linux in the image.
 * It ends when the guest restarts the machine (reboot=t). The boot protocol
 * is Documentation/arch/x86/boot.rst, with the entry in 32-bit mode.
 */
#include <asm/bootparam.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/kvm.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define BOOT_PARAMS	0x10000
#define COMMAND_LINE	0x20000
#define KERNEL		0x100000
#define SERIAL		0x3f8
#define SERIAL_IRQ	4

static int vm;

static void stop(const char *what)
{
	printf("boot: %s: %s\n", what, strerror(errno));
	exit(1);
}

static void check(int result, const char *what)
{
	if (result < 0)
		stop(what);
}

static void *map(size_t size, int flags, int fd)
{
	void *memory = mmap(0, size, PROT_READ | PROT_WRITE, flags, fd, 0);

	if (memory == MAP_FAILED)
		stop("mmap");
	return memory;
}

/* Put the file where the boot protocol wants its two parts. */
static void load(const char *path, unsigned char *memory, size_t size,
		 const char *command_line)
{
	struct boot_params *params = (void *)(memory + BOOT_PARAMS);
	struct setup_header *header = &params->hdr;
	struct stat info;
	unsigned char *file;
	size_t setup, done = 0;
	ssize_t got;
	int fd = open(path, O_RDONLY);

	check(fd, path);
	check(fstat(fd, &info), "fstat");
	file = malloc(info.st_size);
	if (!file)
		stop("malloc");
	while (done < (size_t)info.st_size) {
		got = read(fd, file + done, info.st_size - done);
		if (got <= 0)
			stop("read");
		done += got;
	}
	close(fd);
	memcpy(header, file + 0x1f1, sizeof(*header));
	if (header->header != 0x53726448 || header->version < 0x0206) {
		printf("boot: %s is not a bzImage\n", path);
		exit(1);
	}
	setup = ((header->setup_sects ? header->setup_sects : 4) + 1) * 512;
	if (KERNEL + info.st_size - setup > size) {
		printf("boot: %s does not fit\n", path);
		exit(1);
	}
	memcpy(memory + KERNEL, file + setup, info.st_size - setup);
	free(file);

	strcpy((char *)memory + COMMAND_LINE, command_line);
	header->type_of_loader = 0xff;
	header->loadflags |= LOADED_HIGH;
	header->cmd_line_ptr = COMMAND_LINE;
	params->e820_entries = 2;
	params->e820_table[0].size = 0x9f000;
	params->e820_table[0].type = 1;
	params->e820_table[1].addr = KERNEL;
	params->e820_table[1].size = size - KERNEL;
	params->e820_table[1].type = 1;
}

/* 32-bit mode with flat segments, and the features of the real processor. */
static void set_up(int kvm, int vcpu)
{
	const int entries = 256;
	struct kvm_cpuid2 *cpuid = calloc(1, sizeof(*cpuid) + entries * sizeof(cpuid->entries[0]));
	struct kvm_segment flat = {
		.limit = 0xffffffff, .present = 1, .db = 1, .s = 1, .g = 1,
	};
	struct kvm_regs regs = { .rip = KERNEL, .rsi = BOOT_PARAMS, .rflags = 2 };
	struct kvm_sregs sregs;

	if (!cpuid)
		stop("calloc");
	cpuid->nent = entries;
	check(ioctl(kvm, KVM_GET_SUPPORTED_CPUID, cpuid), "KVM_GET_SUPPORTED_CPUID");
	check(ioctl(vcpu, KVM_SET_CPUID2, cpuid), "KVM_SET_CPUID2");
	free(cpuid);

	check(ioctl(vcpu, KVM_GET_SREGS, &sregs), "KVM_GET_SREGS");
	flat.selector = 0x10;
	flat.type = 11;		/* code, read, accessed */
	sregs.cs = flat;
	flat.selector = 0x18;
	flat.type = 3;		/* data, written, accessed */
	sregs.ds = sregs.es = sregs.fs = sregs.gs = sregs.ss = flat;
	sregs.cr0 |= 1;
	check(ioctl(vcpu, KVM_SET_SREGS, &sregs), "KVM_SET_SREGS");
	check(ioctl(vcpu, KVM_SET_REGS, &regs), "KVM_SET_REGS");
}

/*
 * A 16450 that has always sent what it was given. That is an interrupt
 * when the guest asked for one, which its terminals do.
 */
static struct {
	unsigned char enabled, line, modem, scratch, divisor[2];
	int empty;		/* an interrupt for "empty" has not been seen */
	int level;
} serial;

static void serial_interrupt(void)
{
	struct kvm_irq_level irq = {
		.irq = SERIAL_IRQ,
		.level = (serial.enabled & 2) && serial.empty,
	};

	if ((int)irq.level == serial.level)
		return;
	serial.level = irq.level;
	check(ioctl(vm, KVM_IRQ_LINE, &irq), "KVM_IRQ_LINE");
}

static void serial_write(int offset, unsigned char byte)
{
	if (offset < 2 && serial.line & 0x80) {
		serial.divisor[offset] = byte;
		return;
	}
	switch (offset) {
	case 0:
		putchar(byte);
		if (byte == '\n')
			fflush(stdout);
		serial.empty = 1;
		break;
	case 1:
		if (byte & ~serial.enabled & 2)
			serial.empty = 1;
		serial.enabled = byte & 15;
		break;
	case 3:
		serial.line = byte;
		break;
	case 4:
		serial.modem = byte;
		break;
	case 7:
		serial.scratch = byte;
		break;
	}
	serial_interrupt();
}

static unsigned char serial_read(int offset)
{
	unsigned char byte = 0;

	if (offset < 2 && serial.line & 0x80)
		return serial.divisor[offset];
	switch (offset) {
	case 1:
		return serial.enabled;
	case 2:
		if (!(serial.enabled & 2) || !serial.empty)
			return 1;	/* none */
		serial.empty = 0;
		serial_interrupt();
		return 2;
	case 3:
		return serial.line;
	case 4:
		return serial.modem;
	case 5:
		return 0x60;		/* empty */
	case 6:
		byte = 0xb0;		/* somebody is there */
		if (serial.modem & 0x10)	/* the loop that drivers test with */
			byte = (serial.modem & 3) << 4 | (serial.modem & 12) << 4;
		return byte;
	case 7:
		return serial.scratch;
	}
	return byte;
}

static void port(struct kvm_run *run)
{
	unsigned char *data = (unsigned char *)run + run->io.data_offset;
	unsigned int i, bytes = run->io.size * run->io.count;

	if (run->io.port >= SERIAL && run->io.port < SERIAL + 8 && run->io.size == 1) {
		for (i = 0; i < bytes; i++) {
			if (run->io.direction == KVM_EXIT_IO_OUT)
				serial_write(run->io.port - SERIAL, data[i]);
			else
				data[i] = serial_read(run->io.port - SERIAL);
		}
	} else if (run->io.direction == KVM_EXIT_IO_IN) {
		/* 0 from the clock's chip: no update is in progress. */
		memset(data, run->io.port == 0x71 ? 0 : 0xff, bytes);
	}
}

int main(int argc, char **argv)
{
	size_t size = (argc > 2 ? atoi(argv[2]) : 32) * (size_t)(1 << 20);
	const char *command_line = argc > 3 ? argv[3] : "console=ttyS0 reboot=t panic=-1";
	struct kvm_userspace_memory_region region = { .memory_size = size };
	struct kvm_pit_config pit = { .flags = KVM_PIT_SPEAKER_DUMMY };
	unsigned long long identity_map = 0xfffbc000;
	struct timespec from, to;
	struct kvm_run *run;
	unsigned char *memory;
	long exits = 0;
	int kvm, vcpu, done = 0;

	if (argc < 2 || size < (8 << 20)) {
		printf("usage: %s BZIMAGE [MEGABYTES [COMMAND LINE]]\n", argv[0]);
		return 2;
	}
	kvm = open("/dev/kvm", O_RDWR | O_CLOEXEC);
	check(kvm, "open /dev/kvm");
	vm = ioctl(kvm, KVM_CREATE_VM, 0);
	check(vm, "KVM_CREATE_VM");
	/* Three pages that processors of Intel need for themselves. */
	check(ioctl(vm, KVM_SET_IDENTITY_MAP_ADDR, &identity_map), "KVM_SET_IDENTITY_MAP_ADDR");
	check(ioctl(vm, KVM_SET_TSS_ADDR, 0xfffbd000ul), "KVM_SET_TSS_ADDR");
	check(ioctl(vm, KVM_CREATE_IRQCHIP, 0), "KVM_CREATE_IRQCHIP");
	check(ioctl(vm, KVM_CREATE_PIT2, &pit), "KVM_CREATE_PIT2");
	memory = map(size, MAP_PRIVATE | MAP_ANONYMOUS, -1);
	region.userspace_addr = (unsigned long)memory;
	check(ioctl(vm, KVM_SET_USER_MEMORY_REGION, &region), "KVM_SET_USER_MEMORY_REGION");
	vcpu = ioctl(vm, KVM_CREATE_VCPU, 0);
	check(vcpu, "KVM_CREATE_VCPU");
	run = map(ioctl(kvm, KVM_GET_VCPU_MMAP_SIZE, 0), MAP_SHARED, vcpu);
	load(argv[1], memory, size, command_line);
	set_up(kvm, vcpu);

	clock_gettime(CLOCK_MONOTONIC, &from);
	while (!done) {
		if (ioctl(vcpu, KVM_RUN, 0) < 0) {
			if (errno == EINTR)
				continue;
			stop("KVM_RUN");
		}
		exits++;
		switch (run->exit_reason) {
		case KVM_EXIT_IO:
			port(run);
			break;
		case KVM_EXIT_MMIO:
			if (!run->mmio.is_write)
				memset(run->mmio.data, 0xff, sizeof(run->mmio.data));
			break;
		case KVM_EXIT_SHUTDOWN:
			done = 1;
			break;
		default:
			printf("boot: exit reason %u\n", run->exit_reason);
			return 1;
		}
	}
	clock_gettime(CLOCK_MONOTONIC, &to);
	printf("boot: the guest ended after %ld exits and %lld ms\n", exits,
	       (to.tv_sec - from.tv_sec) * 1000LL + (to.tv_nsec - from.tv_nsec) / 1000000);
	return 0;
}
