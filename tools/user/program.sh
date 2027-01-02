#!/bin/sh
# Compile one C file to an executable for the Pharo machine.
#
#   tools/user/program.sh SOURCE OUT [MUSL]
#
# MUSL is a C library built by musl.sh (its PREFIX): the program is joined
# with it by link.py, and OUT.o is left next to OUT. Without it the program
# has no library and has to define all that it uses.
#
#   CLANG   the compiler (default: clang). It needs the wasm32 target, whose
#           triple the project borrows; nothing is linked.
#   LLVM_LINK, LLVM_AR  as link.py takes them
set -eu
[ $# -eq 2 ] || [ $# -eq 3 ] || { echo "usage: $0 SOURCE OUT [MUSL]" >&2; exit 2; }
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
if [ -n "${3:-}" ]; then
	compile -nostdinc -isystem "$3/include" "$1" -o "$2.o"
	"$HERE/link.py" -o "$2" --libc "$3/lib" "$2.o"
else
	compile -ffreestanding -nostdlib "$1" -o "$2"
fi
echo "$2"
