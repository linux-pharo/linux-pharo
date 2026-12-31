#!/bin/sh
# One round on a machine that has nothing yet: fetch the kernel, build it
# for ARCH=pharo, translate it and call start_kernel. This is what runs on
# rented CPUs when the machine at hand is too small or too busy.
#
#   LLVM2PHARO=/path/to/llvm2pharo tools/boot/fresh.sh WORK [COMMAND LINE]
#
# WORK receives the kernel (WORK/linux), its build (WORK/build) and the
# results (WORK/out: build.log, boot.log, vmlinux.bc, vmlinux.sections).
# What is already in WORK is reused.
#
#   KERNEL_REPO   where to fetch the kernel from
#                 (default: https://github.com/linux-pharo/linux.git)
#   KERNEL_REF    branch or tag (default: pharo-7.4)
#   KERNEL_PATCH  changes to put on top that are not published yet: a diff
#                 (applied; the kernel then calls itself "-dirty") or the
#                 output of git format-patch --stdout (committed)
#   INITRD        a cpio archive for the kernel to unpack (see boot.sh)
#   BOOT_TIMEOUT  seconds after which the boot is stopped (default: 600)
#
# The Pharo VM and image are fetched into the llvm2pharo checkout when it
# has none. Exit status: that of the boot (see boot.sh), or 3 when the
# kernel could not be fetched or patched, 4 when it did not build.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
[ $# -ge 1 ] || { echo "usage: $0 WORK [COMMAND LINE]" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
WORK=$(realpath "$1")
shift
mkdir -p "$WORK/out"

if [ ! -d "$WORK/linux" ]; then
	git clone -q --depth 1 --branch "${KERNEL_REF:-pharo-7.4}" \
		"${KERNEL_REPO:-https://github.com/linux-pharo/linux.git}" "$WORK/linux" || exit 3
	if [ -n "${KERNEL_PATCH:-}" ]; then
		patch=$(realpath "$KERNEL_PATCH")
		if head -n 1 "$patch" | grep -q '^From '; then
			git -C "$WORK/linux" -c user.name=fresh -c user.email=fresh@localhost am -q "$patch" || exit 3
		else
			git -C "$WORK/linux" apply "$patch" || exit 3
		fi
	fi
fi
[ -x "$LLVM2PHARO/build/vm/pharo" ] || [ -n "${PHARO_VM:-}" ] || "$LLVM2PHARO/scripts/get-vm.sh" >/dev/null
[ -e "$LLVM2PHARO/build/image/Pharo.image" ] || [ -n "${PHARO_IMAGE:-}" ] || "$LLVM2PHARO/scripts/get-image.sh" >/dev/null

started=$(date +%s)
if ! "$HERE/build.sh" "$WORK/linux" "$WORK/build" > "$WORK/out/build.log" 2>&1; then
	echo "the kernel did not build:"
	grep -e 'error' -e '\*\*\*' "$WORK/out/build.log" | head -20
	exit 4
fi
grep 'warning:' "$WORK/out/build.log" | sort | uniq -c | sort -rn | head
echo "built in $(( $(date +%s) - started )) s"
cp "$WORK/build/vmlinux.bc" "$WORK/build/arch/pharo/kernel/vmlinux.sections" "$WORK/out/"

started=$(date +%s)
status=0
timeout "${BOOT_TIMEOUT:-600}" "$HERE/boot.sh" "$WORK/build" "$*" > "$WORK/out/boot.log" 2>&1 || status=$?
echo "boot ended with $status after $(( $(date +%s) - started )) s; the end of its output:"
tail -n 40 "$WORK/out/boot.log" | cut -c1-300
exit $status
