#!/bin/sh
# Boot a kernel as tools/boot/boot.sh does, and run a script of your own in
# the same image while the kernel runs.
#
#   LLVM2PHARO=/path/to/llvm2pharo tools/debug/debug.sh BUILD SCRIPT.st [COMMAND LINE]
#
# SCRIPT.st is one expression in Pharo's language, evaluated above the
# kernel's tasks as soon as the kernel has started. It finds the running
# kernel as (Smalltalk at: #LPMachineToDebug) and what its console has shown
# so far as (Smalltalk at: #LPConsoleText) contents. skills/debugging/SKILL.md
# says what to do with them. When the script ends, so does the kernel.
#
#   PHARO_VM, PHARO_IMAGE, LINUX_PHARO_MEMORY, INITRD, CODE_SIZE  see boot.sh
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
[ $# -ge 2 ] || { echo "usage: $0 BUILD SCRIPT.st [COMMAND LINE]" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")
BUILD=$(realpath "$1")
LINUX_PHARO_SCRIPT=$(realpath "$2")
shift 2
export LLVM2PHARO_ROOT="$LLVM2PHARO" LINUX_PHARO_SCRIPT
export LINUX_PHARO_SRC="$HERE/../../src"
export LINUX_PHARO_BITCODE="$BUILD/vmlinux.bc"
export LINUX_PHARO_SECTIONS="$BUILD/arch/pharo/kernel/vmlinux.sections"
export LINUX_PHARO_COMMAND_LINE="$*"
if [ -n "${INITRD:-}" ]; then
	LINUX_PHARO_INITRD=$(realpath "$INITRD")
	export LINUX_PHARO_INITRD
fi
exec "${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --codeSize="${CODE_SIZE:-16m}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/debug.st"
