#!/bin/sh
# Run one user program twice at the same time without a kernel, as two
# processes of one class whose variables are in different places, and
# compare what the two print.
#
#   LLVM2PHARO=/path/to/llvm2pharo tools/user/pair.sh PROGRAM [ARGUMENT...]
#
# The file is translated once. Each of the two runs on a stand-in for the
# kernel with a memory of its own (LPFakeKernel in src/), the first with its
# variables at 64 KiB and the second at 1 MiB, and the two take turns every
# millisecond, wherever they are. A program whose code depended on where its
# variables are would read the other place in one of the two memories, which
# holds zeros.
#
#   PHARO_VM, PHARO_IMAGE, CODE_SIZE   as in run.sh
#
# Prints the output of the first, and one line that says how the two
# compare. Exit status: 0 when both printed the same and ended with the same
# status, 1 when they differ, 125 when one stopped with an error, 2 when the
# file could not be read or translated.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
[ $# -ge 1 ] || { echo "usage: $0 PROGRAM [ARGUMENT...]" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")

export LLVM2PHARO_ROOT="$LLVM2PHARO"
export LINUX_PHARO_SRC="$HERE/../../src"
export LINUX_PHARO_PROGRAM="$(realpath "$1")"
LINUX_PHARO_ARGUMENTS=$(printf '%s\n' "$@")
export LINUX_PHARO_ARGUMENTS

exec "${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --codeSize="${CODE_SIZE:-16m}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/pair.st"
