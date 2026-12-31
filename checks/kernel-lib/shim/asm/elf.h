/* SPDX-License-Identifier: GPL-2.0-only */
/* No ELF loader on this machine; the generic headers only need the names. */
#ifndef _ASM_ELF_H
#define _ASM_ELF_H

#include <linux/elf-em.h>

#define ELF_CLASS	ELFCLASS32
#define ELF_DATA	ELFDATA2LSB
#define ELF_ARCH	EM_NONE

typedef unsigned long elf_greg_t;
typedef elf_greg_t elf_gregset_t[1];
typedef struct { } elf_fpregset_t;

#endif
