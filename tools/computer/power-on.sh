#!/bin/sh
# Switch the computer on: Linux in a Pharo image, from its disk to "login:".
#
#   ./build.sh fetch
#   tools/computer/power-on.sh
#
# The first time this builds the kernel, the system and the image, and
# installs the system on a new disk, WORK/computer/disk.img. From then on it
# only starts. What is written to the disk stays, over a reboot and over
# switching off. Log in as root, without a password; "poweroff" ends it.
#
#   WORK      where build.sh put everything (default: work/ of this repository)
#   DISK_SIZE of a new disk, as mke2fs takes it (default: 256M; the file takes
#             only the room that is used)
#   MORE_DISKS  files that are /dev/pdb, /dev/pdc and so on, with colons between
#             them (default: none)
#   FORWARD   ports of this computer that lead into the other, such as
#             "8080:80" (tools/boot/run.sh)
#   KVM=0     leave /dev/kvm out. Otherwise it is there when this computer has
#             one that you may open
#   BUILD_ONLY  when set to 1, stop before switching on
#
# To have a new disk, delete the file. Arguments are added to the kernel's
# command line.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
. "$ROOT/versions.lock"
WORK=$(cd "${WORK:-$ROOT/work}" && pwd)
export WORK
export LLVM2PHARO="${LLVM2PHARO:-$WORK/llvm2pharo}" PHARO_VM="${PHARO_VM:-$WORK/vm/pharo}"
computer=$WORK/computer
mkdir -p "$computer"

llvm=/usr/lib/llvm-$CLANG_VERSION
[ ! -d "$llvm/bin" ] || PATH=$llvm/bin:$PATH
if [ -z "${LLVM2PHARO_LIBLLVM:-}" ]; then
	LLVM2PHARO_LIBLLVM=libLLVM.so.$CLANG_VERSION.1
	[ ! -e "$llvm/lib/$LLVM2PHARO_LIBLLVM" ] || LLVM2PHARO_LIBLLVM=$llvm/lib/$LLVM2PHARO_LIBLLVM
	export LLVM2PHARO_LIBLLVM
fi
[ -e "$WORK/build-computer/vmlinux.bc" ] || KERNEL_FEATURES=computer "$ROOT/build.sh" build
if [ ! -e "$computer/vmlinux.image" ]; then
	echo "making the image; the output is in $computer/image.log"
	# The full image, not the minimal one: /dev/kvm needs the FFI.
	GROUPS_TO_LOAD="kvm network" MININET_PHARO_PACKAGES="${MININET_SRC:-$WORK/mininet-pharo}/src" \
		PHARO_MINIMAL_IMAGE="$LLVM2PHARO/build/image/Pharo.image" \
		"$ROOT/tools/boot/run-image.sh" "$WORK/build-computer" "$computer/new.image" > "$computer/image.log" 2>&1 ||
		{ tail -n 20 "$computer/image.log" >&2; exit 1; }
	mv "$computer/new.changes" "$computer/vmlinux.changes"
	mv "$computer/new.image" "$computer/vmlinux.image"
fi
if [ ! -e "$computer/disk.img" ]; then
	echo "installing the system on $computer/disk.img"
	"$HERE/system.sh" "$computer/system"
	"$HERE/make-disk.sh" "$computer/system" "$computer/new.img" "${DISK_SIZE:-256M}"
	mv "$computer/new.img" "$computer/disk.img"
fi
[ "${BUILD_ONLY:-}" != 1 ] || exit 0

DISK=$computer/disk.img${MORE_DISKS:+:$MORE_DISKS} NETWORK=${NETWORK:-1} exec "$ROOT/tools/boot/run.sh" "$computer/vmlinux.image" \
	console=pharo root=/dev/pda quiet "$@"
