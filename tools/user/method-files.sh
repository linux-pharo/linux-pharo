#!/bin/sh
# Turn executables from LLVM bitcode into method files, the form an image
# without the translator can load: the same program as finished methods,
# with its data placed when it is started (kind 1 of llvm2pharo's method
# file). Each PROGRAM is translated once, as the image would translate it
# when the kernel starts it, and written to OUT under its own name.
#
#   LLVM2PHARO=/path/to/llvm2pharo tools/user/method-files.sh OUT PROGRAM...
#
#   PHARO_VM, PHARO_IMAGE   as in run.sh
#
# Prints one line for each program: its functions, how many of them stop at
# something that could not be translated, the size of its data and of the
# file. Exit status: 0, or 2 when a file is not bitcode with a function
# _start.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
[ $# -ge 2 ] || { echo "usage: $0 OUT PROGRAM..." >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")
mkdir -p "$1"
LINUX_PHARO_OUT=$(cd "$1" && pwd)
shift
LINUX_PHARO_PROGRAMS=$(for program in "$@"; do realpath "$program"; done)
export LINUX_PHARO_OUT LINUX_PHARO_PROGRAMS
export LLVM2PHARO_ROOT="$LLVM2PHARO"
export LINUX_PHARO_SRC="$HERE/../../src"

exec "${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/method-files.st"
