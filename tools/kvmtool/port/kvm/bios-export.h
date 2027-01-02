/* SPDX-License-Identifier: GPL-2.0 */
/*
 * In place of kvmtool's x86/include/kvm/bios-export.h: the BIOS is an array
 * here and not two symbols of an assembler file, one behind the other.
 */
#ifndef BIOS_EXPORT_H_
#define BIOS_EXPORT_H_

struct kvm;

extern char bios_rom[];
extern const unsigned long bios_rom_length;

#define bios_rom_size		bios_rom_length

extern void setup_bios(struct kvm *kvm);

#endif /* BIOS_EXPORT_H_ */
