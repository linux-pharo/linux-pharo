#!/bin/sh
# Translate a kernel built with ARCH=pharo and call its start_kernel.
#
#   LLVM2PHARO=/path/to/llvm2pharo tools/boot/boot.sh BUILD [COMMAND LINE]
#
# BUILD is the kernel's build directory. It holds vmlinux.bc and
# arch/pharo/kernel/vmlinux.sections, the output of
#   make ARCH=pharo LLVM=1 vmlinux.bc
#
#   PHARO_VM            the Pharo VM launcher  (default: llvm2pharo's build/vm/pharo)
#   PHARO_IMAGE         the Pharo image, never modified
#                       (default: llvm2pharo's build/image/Pharo.image)
#   LINUX_PHARO_MEMORY  size of the linear memory in bytes (default: 64 MiB)
#   INITRD              a cpio archive, not compressed, that the kernel
#                       unpacks as its root file system (default: none)
#
# The kernel's console is this script's standard output. When the kernel
# stops with an error, the error and the C functions that were running are
# printed, innermost first. Exit status: 0 when start_kernel returned or
# the kernel halted, 1 when it stopped with an error, 2 when the kernel
# could not be read.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
[ $# -ge 1 ] || { echo "usage: $0 BUILD [COMMAND LINE]" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")
BUILD=$(realpath "$1")
shift

export LLVM2PHARO_ROOT="$LLVM2PHARO"
export LINUX_PHARO_SRC="$HERE/../../src"
export LINUX_PHARO_BITCODE="$BUILD/vmlinux.bc"
export LINUX_PHARO_SECTIONS="$BUILD/arch/pharo/kernel/vmlinux.sections"
export LINUX_PHARO_COMMAND_LINE="$*"
if [ -n "${INITRD:-}" ]; then
	LINUX_PHARO_INITRD=$(realpath "$INITRD")
	export LINUX_PHARO_INITRD
fi

exec "${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/boot.st"
