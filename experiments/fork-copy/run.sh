#!/bin/sh
# Try fork without an MMU (decision 0018, option 3) on a stand-in for the
# kernel: compile fork.c, translate it, and run it on LPForkKernel (src/).
#
#   LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh check     # about a minute
#   LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh broken    # what a copy of contexts alone gets wrong
#   LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh measure   # the numbers, on a quiet machine
#   LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh jit       # which methods of a copied chain have machine code
#   LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh uaccess   # what reading and writing user memory costs
#   LLVM2PHARO=/path/to/llvm2pharo experiments/fork-copy/run.sh case chain 100 3
#
#   FORK_FORM    own: every process has a ByteArray to itself, and a fork
#                copies it (check then compares with expected-own.txt).
#                Default: copy at fork, exchange at the switch
#
#   PHARO_VM     the Pharo VM launcher (default: llvm2pharo's build/vm/pharo)
#   PHARO_IMAGE  the Pharo image, never modified
#                (default: llvm2pharo's build/image/Pharo.image)
#   BUILD        where everything is written (default: build/ in this directory)
#   CLANG        the compiler (default: clang)
#   FORK_...     see case.st
#
# check compares what the cases print with expected.txt, without the lines
# that start with note: or time:. Exit status: 0 when they are the same.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
[ $# -ge 1 ] || { echo "usage: $0 check|broken|measure|jit|uaccess|case ARGUMENT..." >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")
BUILD=${BUILD:-$HERE/build}
PHARO_VM=${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}
PHARO_IMAGE=${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}
mkdir -p "$BUILD"
BUILD=$(realpath "$BUILD")
export LLVM2PHARO_ROOT="$LLVM2PHARO"
export LINUX_PHARO_SRC="$HERE/../../src"
export FORK_SRC="$HERE/src"
export FORK_PROGRAM="$BUILD/fork.bc"

pharo() {
	image=$1
	shift
	"$PHARO_VM" --headless "$image" --no-default-preferences "$@"
}

# The kernel's own three -f flags, so that user code is the same C dialect.
"${CLANG:-clang}" --target=wasm32-unknown-unknown -O2 -ffreestanding -nostdlib \
	-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
	-Wall -Wextra -Werror -c -emit-llvm "$HERE/fork.c" -o "$FORK_PROGRAM"

# BUILD/fork.image: the Pharo image with llvm2pharo and the experiment loaded.
cp "$PHARO_IMAGE" "$BUILD/fork.image"
cp "${PHARO_IMAGE%.image}.changes" "$BUILD/fork.changes"
for sources in "$(dirname "$PHARO_IMAGE")"/*.sources; do
	[ -e "$BUILD/$(basename "$sources")" ] || cp "$sources" "$BUILD/"
done
pharo "$BUILD/fork.image" st "$LLVM2PHARO/scripts/load.st" "$HERE/load.st"

# run SETTING... -- ARGUMENT...: one case, with settings like FORK_COPIER=chain.
run() {
	settings=
	while [ "$1" != -- ]; do
		settings="$settings $1"
		shift
	done
	shift
	env $settings FORK_CASE="$*" "$PHARO_VM" --headless "$BUILD/fork.image" --no-default-preferences st "$HERE/case.st"
}

# What has to work, and does.
check_cases() {
	run -- chain 10 1
	run -- chain 100 3
	run -- chain 1000 3
	run FORK_FIRST=parent -- chain 10 3
	run FORK_COPIER=chain -- chain 100 3
	run -- chain 10 4
	run -- unwind
	run -- handler
	run -- block
	run -- jump
	run -- wide
	run -- ping 1000 65536
	run -- shell 100 65536 30
	run FORK_FIRST=parent -- shell 100 65536 30
}

# The same with the contexts copied and nothing else (Context>>copyTo: and
# the receiver). Each of these goes wrong, in the way README.md describes.
broken_cases() {
	run FORK_COPIER=chain -- unwind
	run FORK_COPIER=chain -- handler
	run FORK_COPIER=chain -- block
	run FORK_COPIER=chain -- wide
}

measure_cases() {
	echo "# copying a chain of contexts, by depth"
	for depth in 10 100 1000; do
		run FORK_REPEATS=50 -- chain $depth 1
		run FORK_REPEATS=50 FORK_COPIER=chain -- chain $depth 1
	done
	echo "# copies inside the kernel's memory"
	FORK_MEMORY=83886080 pharo "$BUILD/fork.image" st "$HERE/memory.st"
	echo "# parent and child taking turns: ROUNDS each, with BYTES that a fork copies"
	for pair in 2000:65536 500:1048576 100:8388608 50:16777216; do
		run FORK_MEMORY=67108864 -- ping ${pair%:*} ${pair#*:}
		run FORK_MEMORY=67108864 FORK_EXCHANGE=0 -- ping ${pair%:*} ${pair#*:}
	done
	echo "# 200 times fork, exit in the child, wait: a shell running a command, 30 calls deep"
	for bytes in 65536 1048576 8388608; do
		run FORK_MEMORY=67108864 -- shell 200 $bytes 30
		run FORK_MEMORY=67108864 FORK_FIRST=parent -- shell 200 $bytes 30
	done
}

case $1 in
check)
	check_cases | tee "$BUILD/check.out"
	grep -v -e '^note:' -e '^time:' "$BUILD/check.out" > "$BUILD/check.lines"
	diff -u "$HERE/expected${FORK_FORM:+-$FORK_FORM}.txt" "$BUILD/check.lines" && echo "== as expected"
	;;
broken)
	broken_cases
	;;
measure)
	measure_cases > "$BUILD/measure.out"
	grep -v -e '^parent:' -e '^child:' -e '^note: wide' "$BUILD/measure.out"
	;;
jit)
	for arguments in "chain 10 1" "chain 1000 3" unwind handler block jump wide; do
		run FORK_XRAY=1 -- $arguments | grep -e '^==' -e '^note: contexts'
	done
	;;
uaccess)
	pharo "$BUILD/fork.image" st "$HERE/uaccess.st"
	;;
case)
	shift
	run -- "$@"
	;;
*)
	echo "usage: $0 check|broken|measure|jit|uaccess|case ARGUMENT..." >&2
	exit 2
	;;
esac
