#!/bin/sh
# Compile the programs of this directory to executables for the Pharo
# machine and, when a kernel tree is given, pack one into an initramfs.
#
#   tools/user/build.sh OUT
#
#   CLANG   the compiler (default: clang). It needs the wasm32 target, whose
#           triple the project borrows; nothing is linked.
#   MUSL    a C library built by musl.sh (its PREFIX). When set, OUT/hello
#           is built too: hello.c, joined with the library by link.py.
#   LINUX   a Linux source tree. When set, OUT/initramfs.cpio is written with
#           the tree's own scripts/gen_init_cpio.c: /dev/console, /init and,
#           when it was built and is not the /init itself, /hello, which
#           the small init starts when it is done.
#   INIT    the program that becomes /init: init (default) or hello
#
# An executable is LLVM bitcode. That is what the machine executes when the
# image holds the translator, which today it always does.
set -eu
[ $# -eq 1 ] || { echo "usage: $0 OUT" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
OUT=$(cd "$1" && pwd)
INIT=${INIT:-init}

# The kernel's own three -f flags, so that user code is the same C dialect.
compile() {
	"${CLANG:-clang}" --target=wasm32-unknown-unknown -O2 \
		-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
		-Wall -Wextra -c -emit-llvm "$@"
}
compile -ffreestanding -nostdlib "$HERE/init.c" -o "$OUT/init"
echo "$OUT/init"

if [ -n "${MUSL:-}" ]; then
	MUSL=$(realpath "$MUSL")
	compile -nostdinc -isystem "$MUSL/include" "$HERE/hello.c" -o "$OUT/hello.o"
	"$HERE/link.py" -o "$OUT/hello" --libc "$MUSL/lib" "$OUT/hello.o"
	echo "$OUT/hello"
fi
[ -e "$OUT/$INIT" ] || { echo "no $INIT was built (hello needs MUSL)" >&2; exit 2; }

[ -n "${LINUX:-}" ] || exit 0
"${HOSTCC:-cc}" -O1 -o "$OUT/gen_init_cpio" "$LINUX/scripts/gen_init_cpio.c"
cat > "$OUT/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
file /init $OUT/$INIT 0755 0 0
LIST
if [ "$INIT" != hello ] && [ -e "$OUT/hello" ]; then
	echo "file /hello $OUT/hello 0755 0 0" >> "$OUT/initramfs.list"
fi
"$OUT/gen_init_cpio" "$OUT/initramfs.list" > "$OUT/initramfs.cpio"
echo "$OUT/initramfs.cpio"
