#!/bin/sh
# Run a user program without a kernel: translate its bitcode and start it on
# a stand-in that answers a few system calls (LPFakeKernel in src/).
#
#   LLVM2PHARO=/path/to/llvm2pharo tools/user/run.sh PROGRAM [ARGUMENT...]
#
#   PHARO_VM           the Pharo VM launcher  (default: llvm2pharo's build/vm/pharo)
#   PHARO_IMAGE        the Pharo image, never modified
#                      (default: llvm2pharo's build/image/Pharo.image)
#   CODE_SIZE          the room for the JIT's machine code (default: 16m;
#                      tools/boot/run.sh says why)
#   LINUX_PHARO_TRACE  when set to 1, print every system call to the standard error
#
# The program's file descriptors 1 and 2 are this script's standard output.
# Its environment is HOME=/ and TERM=linux, what the kernel gives init.
# Exit status: the program's; 125 when it stopped with an error or returned
# from _start; 2 when it could not be read or translated.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
[ $# -ge 1 ] || { echo "usage: $0 PROGRAM [ARGUMENT...]" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")

export LLVM2PHARO_ROOT="$LLVM2PHARO"
export LINUX_PHARO_SRC="$HERE/../../src"
export LINUX_PHARO_PROGRAM="$(realpath "$1")"
# Arguments are handed over one per line: the first is the program's name.
LINUX_PHARO_ARGUMENTS=$(printf '%s\n' "$@")
export LINUX_PHARO_ARGUMENTS

exec "${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --codeSize="${CODE_SIZE:-16m}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/run.st"
