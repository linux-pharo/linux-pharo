#!/bin/sh
# Two machines in one image, joined by a switch: each pings the other, and
# one sends the other a megabyte. Everything is built that is not there yet.
#
#   ./build.sh fetch
#   tools/network/pair.sh [SCRIPT.st]
#
# SCRIPT.st is evaluated when both machines have a prompt; it finds them as
# (Smalltalk at: #LPPair), see pair.st (default: ping.st next to this file).
# Exit status: that of the script, 0 when both pings and the file arrived.
#
#   WORK         where build.sh has put its sources and where everything
#                built here goes, in WORK/pair (default: ./work)
#   LINUX_SRC, LLVM2PHARO, MUSL_SRC, MININET_SRC, BUSYBOX_SRC, PHARO_VM
#                as build.sh takes them (default: those in WORK)
#   PHARO_IMAGE  the Pharo image, never modified (default: llvm2pharo's)
#   KERNEL_IMAGE an image that holds llvm2pharo, the packages of this
#                repository and a kernel's class as the global LPKernel: used
#                instead, and nothing is loaded or translated
#   MTU          of both devices (default: 1500)
#   PROGRAMS     more programs for the machines, as NAME=FILE separated by
#                spaces; each becomes /bin/NAME
#   LINUX_PHARO_MEMORY  of each machine, in bytes (default: 64 MiB)
#
#   START        another script than pair.st, which starts machines of its own
#                (pingall.sh, qemu.sh)
#   INIT         another /init of the machines (default: init next to this file)
#   BUSYBOX_EXTRA  a file with more options of busybox on top of busybox.config;
#                that busybox is built apart, with the kernel's headers, in
#                WORK/pair/busybox-NAME (gns3.sh: ip and setsid)
#   LINUX_PHARO_GROUPS  what to load of this repository (default: network)
#
# Needs what build.sh needs, clang and its tools by their plain names.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
WORK=$(realpath "${WORK:-work}")
script=$(realpath "${1:-$HERE/ping.st}")
LINUX_SRC=${LINUX_SRC:-$WORK/linux}
MUSL_SRC=${MUSL_SRC:-$WORK/musl-pharo}
MININET_SRC=$(realpath "${MININET_SRC:-$WORK/mininet-pharo}")
BUSYBOX_SRC=${BUSYBOX_SRC:-$WORK/busybox-src}
LLVM2PHARO=$(realpath "${LLVM2PHARO:-$WORK/llvm2pharo}")
PHARO_VM=${PHARO_VM:-$WORK/vm/pharo}
export LLVM="${LLVM:-1}" LLVM2PHARO PHARO_VM
# Where Debian and Ubuntu put clang and libLLVM, as in build.sh
. "$ROOT/versions.lock"
llvm=/usr/lib/llvm-$CLANG_VERSION
[ ! -d "$llvm/bin" ] || PATH=$llvm/bin:$PATH
if [ -z "${LLVM2PHARO_LIBLLVM:-}" ] && [ -e "$llvm/lib/libLLVM.so.$CLANG_VERSION.1" ]; then
	export LLVM2PHARO_LIBLLVM="$llvm/lib/libLLVM.so.$CLANG_VERSION.1"
fi

out=$WORK/pair
mkdir -p "$out"
[ -e "$out/build/vmlinux.bc" ] ||
	FRAGMENTS="$ROOT/experiments/kernel-features/fragments/net.config $HERE/kernel.config" \
		"$ROOT/tools/boot/build.sh" "$LINUX_SRC" "$out/build" > "$out/build.log" 2>&1
[ -e "$out/libc/lib/libc.a" ] || "$ROOT/tools/user/musl.sh" "$MUSL_SRC" "$out/libc" > "$out/libc.log" 2>&1
busybox=$out/busybox
fragments=$HERE/busybox.config
headers=
if [ -n "${BUSYBOX_EXTRA:-}" ]; then
	extra=$(realpath "$BUSYBOX_EXTRA")
	busybox=$out/busybox-$(basename "$extra" .config)
	fragments="$fragments $extra"
	headers=$out/headers/include
	[ -e "$headers/linux/types.h" ] ||
		make -C "$LINUX_SRC" ARCH=pharo O="$out/headers-build" headers_install INSTALL_HDR_PATH="$out/headers" > "$out/headers.log" 2>&1
fi
[ -e "$busybox/busybox" ] || FRAGMENTS=$fragments KERNEL_HEADERS=$headers \
	"$ROOT/tools/user/busybox.sh" "$BUSYBOX_SRC" "$out/libc" "$busybox" > "$busybox.log" 2>&1

[ -e "$out/gen_init_cpio" ] || "${HOSTCC:-cc}" -O1 -o "$out/gen_init_cpio" "$LINUX_SRC/scripts/gen_init_cpio.c"
{
	echo "dir /dev 0755 0 0"
	echo "nod /dev/console 0600 0 0 c 5 1"
	echo "nod /dev/null 0666 0 0 c 1 3"
	echo "nod /dev/urandom 0444 0 0 c 1 9"
	echo "dir /proc 0755 0 0"
	echo "file /init $(realpath "${INIT:-$HERE/init}") 0755 0 0"
	sed 's|/[^/]*$||' "$busybox/busybox.links" | sort -u | while read -r directory; do
		while [ -n "$directory" ]; do
			echo "dir $directory 0755 0 0"
			directory=${directory%/*}
		done
	done | sort -u
	echo "file /bin/busybox $busybox/busybox 0755 0 0"
	sed 's|.*|slink & /bin/busybox 0777 0 0|' "$busybox/busybox.links"
	for program in ${PROGRAMS:-}; do
		echo "file /bin/${program%%=*} $(realpath "${program#*=}") 0755 0 0"
	done
} > "$out/initramfs.list"
"$out/gen_init_cpio" "$out/initramfs.list" > "$out/initramfs.cpio"

export LLVM2PHARO_ROOT="$LLVM2PHARO" LINUX_PHARO_SRC="$ROOT/src" MININET_PHARO_PACKAGES="$MININET_SRC/src"
export LINUX_PHARO_BITCODE="$out/build/vmlinux.bc"
export LINUX_PHARO_SECTIONS="$out/build/arch/pharo/kernel/vmlinux.sections"
export LINUX_PHARO_INITRD="$out/initramfs.cpio" LINUX_PHARO_SCRIPT="$script" LINUX_PHARO_MTU="${MTU:-1500}"
image=${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}
load=$LLVM2PHARO/scripts/load.st
if [ -n "${KERNEL_IMAGE:-}" ]; then image=$KERNEL_IMAGE load=; fi
exec "$PHARO_VM" --codeSize="${CODE_SIZE:-16m}" --headless "$image" --no-default-preferences st \
	${load:+"$load"} "$HERE/kernel.st" "${START:-$HERE/pair.st}"
