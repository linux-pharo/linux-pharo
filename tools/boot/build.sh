#!/bin/sh
# Build a kernel for ARCH=pharo: the configuration, then vmlinux.bc and its
# table of sections.
#
#   tools/boot/build.sh KERNEL BUILD
#
# KERNEL is a checkout of the kernel fork (branch pharo-7.4); BUILD is where
# the output goes (make's O=), and what boot.sh takes. An existing
# configuration in BUILD is kept. Needs clang 21 with llvm-link and the
# kernel's usual host tools (make, gcc, flex, bison, bc).
#
#   LLVM   as the kernel's make takes it: 1 for clang, -21 for clang-21,
#          a directory ending in / (default: 1, or -21 when there is no clang)
#   FRAGMENTS  files with options to put on top of a new configuration,
#          separated by spaces (default: none)
#   JOBS   parallel jobs (default: the number of CPUs)
set -eu
[ $# -eq 2 ] || { echo "usage: $0 KERNEL BUILD" >&2; exit 2; }
KERNEL=$(realpath "$1")
mkdir -p "$2"
BUILD=$(realpath "$2")
if [ -z "${LLVM:-}" ]; then
	if command -v clang >/dev/null 2>&1; then LLVM=1; else LLVM=-21; fi
fi

# The banner names who built the kernel and where; keep that out of logs.
run() {
	make -C "$KERNEL" ARCH=pharo LLVM="$LLVM" O="$BUILD" -j"${JOBS:-$(nproc)}" \
		KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-linux}" KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-pharo}" "$@"
}
if [ ! -e "$BUILD/.config" ]; then
	run tinyconfig
	if [ -n "${FRAGMENTS:-}" ]; then
		# The list is split at its spaces.
		cat $FRAGMENTS >> "$BUILD/.config"
		run olddefconfig
	fi
fi
run vmlinux.bc
ls -l "$BUILD/vmlinux.bc" "$BUILD/arch/pharo/kernel/vmlinux.sections"
