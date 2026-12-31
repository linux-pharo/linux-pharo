/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * The configuration the lib/ files are compiled with, written by hand: what the
 * kernel's build system would put in include/generated/autoconf.h for a 32-bit
 * machine with one CPU and no MMU. It will be replaced by a real configuration
 * once arch/pharo exists.
 */
#define CONFIG_32BIT 1
#define CONFIG_HZ 100
#define CONFIG_NR_CPUS 1
#define CONFIG_PAGE_SHIFT 12
#define CONFIG_FLATMEM 1
#define CONFIG_GENERIC_CSUM 1
#define CONFIG_LOG_BUF_SHIFT 14
#define CONFIG_CONSOLE_LOGLEVEL_DEFAULT 7
#define CONFIG_MESSAGE_LOGLEVEL_DEFAULT 4
#define CONFIG_BASE_SMALL 1
#define CONFIG_GENERIC_ATOMIC64 1
#define CONFIG_THREAD_INFO_IN_TASK 1
#define CONFIG_TINY_RCU 1
#define CONFIG_TINY_SRCU 1
