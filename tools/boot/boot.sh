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
#   INPUT               a file whose bytes are typed on the kernel's console
#                       before it starts, followed by the end-of-file key
#                       (default: none). INPUT=/dev/stdin reads standard
#                       input to its end first.
#   DISK                files that are the machine's disks, with colons between
#                       them: the first is /dev/pda, the second /dev/pdb. What
#                       the kernel writes is there at the next start. One that
#                       may not be written can only be read. Each belongs to one
#                       machine at a time. Only for a kernel with the block
#                       layer (default: none)
#   KVM                 whether the kernel's programs find a /dev/kvm, which is
#                       the host's (docs/design/kvm.md): 1 or 0 (default: 1
#                       when this process may open the host's)
#   SETUP               a file with a block of Smalltalk that is given the
#                       machine before it starts, to attach more to it
#                       (default: none; tools/kvmtool/gateway.st is one)
#   CODE_SIZE           the room for the JIT's machine code, as the VM's
#                       --codeSize takes it (default: 16m; run.sh says why).
#                       The translator runs in the same image and is about a
#                       second slower for it: 1280k is quicker for a boot
#                       that ends at the first prompt.
#
# Without INPUT and with a terminal as standard input, what is typed there
# goes to the kernel's console. The terminal is taken out of line mode and
# its echo is turned off for that time, because the kernel edits the line
# and echoes; Ctrl-C still ends the boot.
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
# As with a processor that has no virtualization, nothing is said without one.
if [ -z "${KVM:-}" ] && [ -c /dev/kvm ] && [ -r /dev/kvm ] && [ -w /dev/kvm ]; then KVM=1; fi
[ "${KVM:-}" != 1 ] || export LINUX_PHARO_KVM=1
if [ -n "${DISK:-}" ]; then
	. "$HERE/disks.sh"
	take_disks "$DISK"
	export LINUX_PHARO_DISKS="$DISKS"
fi
[ -z "${SETUP:-}" ] || LINUX_PHARO_SETUP=$(realpath "$SETUP")
[ -z "${SETUP:-}" ] || export LINUX_PHARO_SETUP
if [ -n "${INITRD:-}" ]; then
	LINUX_PHARO_INITRD=$(realpath "$INITRD")
	export LINUX_PHARO_INITRD
fi

if [ -n "${INPUT:-}" ]; then
	# Read here, not by the image: a file is read to its end, and
	# /dev/stdin may be a pipe.
	typed=$(mktemp)
	trap 'rm -f "$typed"' EXIT
	trap 'exit 130' INT TERM HUP
	cat "$INPUT" > "$typed"
	export LINUX_PHARO_INPUT="$typed"
elif [ -t 0 ]; then
	terminal=$(stty -g)
	trap 'stty "$terminal"' EXIT
	trap 'exit 130' INT TERM HUP
	stty -icanon -echo
	export LINUX_PHARO_TERMINAL=1
fi

status=0
"${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --codeSize="${CODE_SIZE:-16m}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/boot.st" || status=$?
exit $status
