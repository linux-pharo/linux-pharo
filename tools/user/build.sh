#!/bin/sh
# Compile the small init to an executable for the Pharo machine and, when a
# kernel tree is given, pack it into an initramfs.
#
#   tools/user/build.sh OUT
#
#   CLANG   the compiler (default: clang). It needs the wasm32 target, whose
#           triple the project borrows; nothing is linked.
#   LINUX   a Linux source tree. When set, OUT/initramfs.cpio is written with
#           the tree's own scripts/gen_init_cpio.c: /init and /dev/console.
#
# OUT/init is LLVM bitcode. That is what the machine executes when the image
# holds the translator, which today it always does.
set -eu
[ $# -eq 1 ] || { echo "usage: $0 OUT" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
OUT=$(cd "$1" && pwd)

# The kernel's own three -f flags, so that user code is the same C dialect.
"${CLANG:-clang}" --target=wasm32-unknown-unknown -O2 -ffreestanding -nostdlib \
	-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
	-Wall -Wextra -c -emit-llvm "$HERE/init.c" -o "$OUT/init"
echo "$OUT/init"

[ -n "${LINUX:-}" ] || exit 0
"${HOSTCC:-cc}" -O1 -o "$OUT/gen_init_cpio" "$LINUX/scripts/gen_init_cpio.c"
cat > "$OUT/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
file /init $OUT/init 0755 0 0
LIST
"$OUT/gen_init_cpio" "$OUT/initramfs.list" > "$OUT/initramfs.cpio"
echo "$OUT/initramfs.cpio"
