#!/bin/sh
# Build the Linux that runs as the guest: x86_64, as small as it gets, with
# guest-init.c as its only program.
#
#   tools/kvm/guest.sh KERNEL OUT
#
# KERNEL is the kernel tree that the Linux in the image is built from too
# (the guest is its ARCH=x86); OUT gets guest.bzImage. Needs gcc for x86_64
# and the kernel's usual host tools, libelf's headers among them.
#
#   JOBS    parallel jobs (default: the number of CPUs)
#   CROSS_COMPILE  as the kernel's make takes it, such as x86_64-linux-gnu-
#   X86_HEADERS  the headers of ARCH=x86, as headers_install leaves them
#           (default: OUT/x86-headers/include)
set -eu
[ $# -eq 2 ] || { echo "usage: $0 KERNEL OUT" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
KERNEL=$(realpath "$1")
mkdir -p "$2"
OUT=$(realpath "$2")
BUILD=$OUT/guest
FILES=$OUT/guest-files
mkdir -p "$BUILD" "$FILES"
"${CROSS_COMPILE:-}gcc" -O2 -Wall -static -nostdlib -fno-asynchronous-unwind-tables -fno-ident -fno-stack-protector \
	-I"$KERNEL/tools/include/nolibc" -isystem "${X86_HEADERS:-$OUT/x86-headers/include}" \
	-o "$FILES/init" "$HERE/guest-init.c"
cat > "$FILES/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
file /init $FILES/init 0755 0 0
LIST
run() {
	make -C "$KERNEL" ARCH=x86 O="$BUILD" -j"${JOBS:-$(nproc)}" \
		KBUILD_BUILD_USER=linux KBUILD_BUILD_HOST=pharo "$@"
}
if [ ! -e "$BUILD/.config" ]; then
	run tinyconfig
	{
		cat "$HERE/guest.config"
		echo "CONFIG_INITRAMFS_SOURCE=\"$FILES/initramfs.list\""
	} >> "$BUILD/.config"
	run olddefconfig
fi
run bzImage
cp "$BUILD/arch/x86/boot/bzImage" "$OUT/guest.bzImage"
ls -l "$OUT/guest.bzImage"
