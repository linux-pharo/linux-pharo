#!/bin/sh
# What copying memory in blocks changes (docs/measurements.md, "Copying in blocks").
#
#   LLVM2PHARO=/path/to/llvm2pharo experiments/block-copy/run.sh calls MODULE.bc
#   LLVM2PHARO=/path/to/llvm2pharo experiments/block-copy/run.sh workload BUILD INITRD
#
# calls: the cost of one call by length. MODULE.bc is build/all.bc of
# checks/kernel-lib, which holds the C functions of lib/string.c.
# workload: boot the kernel in BUILD (tools/boot/build.sh) with the file
# system INITRD (tools/user/build.sh with MUSL and BUSYBOX) to a shell and
# time commands. A kernel and a C library that define memcpy, memset and
# memmove run their own, so the same script measures before and after.
# COUNT=1 also counts the calls by length; do not read times from that run.
#
# PHARO_VM, PHARO_IMAGE and LLVM2PHARO_LIBLLVM as for tools/boot/boot.sh.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")
export LLVM2PHARO_ROOT="$LLVM2PHARO"
export LINUX_PHARO_SRC="$HERE/../../src"
case "${1:-} $#" in
	'calls 2')
		LINUX_PHARO_BITCODE=$(realpath "$2") ;;
	'workload 3')
		LINUX_PHARO_BITCODE=$(realpath "$2/vmlinux.bc")
		LINUX_PHARO_SECTIONS=$(realpath "$2/arch/pharo/kernel/vmlinux.sections")
		LINUX_PHARO_INITRD=$(realpath "$3")
		export LINUX_PHARO_SECTIONS LINUX_PHARO_INITRD ;;
	*) sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p}' "$0" >&2; exit 2 ;;
esac
export LINUX_PHARO_BITCODE
exec "${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/load.st" "$HERE/$1.st"
