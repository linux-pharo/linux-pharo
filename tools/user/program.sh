#!/bin/sh
# Compile a C program to an executable for the Pharo machine.
#
#   tools/user/program.sh SOURCE OUT [MUSL [SOURCE...]]
#
# MUSL is a C library built by musl.sh (its PREFIX): the program is joined
# with it by link.py, and OUT.o is left next to OUT; further sources are part of
# the program. Without it the program
# has no library and has to define all that it uses.
#
#   CLANG   the compiler (default: clang). It needs the wasm32 target, whose
#           triple the project borrows; nothing is linked.
#   HEADERS a directory of headers after those of the C library
#   LLVM_LINK, LLVM_AR  as link.py takes them
set -eu
[ $# -ge 2 ] || { echo "usage: $0 SOURCE OUT [MUSL [SOURCE...]]" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)

# The kernel's own three -f flags, so that user code is the same C dialect, and a
# long double that is a double, as in the C library (musl.sh). With -fmath-errno
# a call of pow or sin stays a call of the C library's function, where clang
# would otherwise write an LLVM intrinsic that the translator does not compute.
compile() {
	"${CLANG:-clang}" --target=wasm32-unknown-unknown -Xclang -mlong-double-64 -fmath-errno -O2 \
		-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
		-Wall -Wextra -c -emit-llvm "$@"
}
out=$2
if [ -n "${3:-}" ]; then
	source=$1 musl=$3
	shift 3
	compile -nostdinc -isystem "$musl/include" ${HEADERS:+-isystem "$HEADERS"} "$source" -o "$out.o"
	objects=
	for source in "$@"; do
		object=$out-$(basename "$source" .c).o
		compile -nostdinc -isystem "$musl/include" ${HEADERS:+-isystem "$HEADERS"} "$source" -o "$object"
		objects="$objects $object"
	done
	# The list is split at its spaces.
	"$HERE/link.py" -o "$out" --libc "$musl/lib" "$out.o" $objects
else
	compile -ffreestanding -nostdlib "$1" -o "$2"
fi
chmod +x "$out"
echo "$out"
