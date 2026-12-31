#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Compile files of the Linux kernel's lib/ to LLVM bitcode for the wasm32 triple,
# without the kernel's build system and without an architecture directory.
#
#   KERNEL_SRC=/path/to/linux ./compile.sh lib/string.c lib/sort.c ...
#
# The kernel tree is only read, and nothing of it is copied here. Output goes to
# $BUILD/bc/NAME.bc (BUILD defaults to ./build); when a file does not compile, the
# compiler's messages are kept in $BUILD/bc/NAME.err and the script goes on.
#
# The headers come from three places, searched in this order:
#   shim/        what an architecture must provide itself (written here, kept small)
#   $BUILD/gen/  asm/X.h wrappers for every include/asm-generic/X.h, as Kbuild's
#                generic-y would generate them, and the generated headers
#                (timeconst.h, bounds.h, the crc32 table)
#   the kernel's own include/ and include/uapi/
set -eu
: "${KERNEL_SRC:?set KERNEL_SRC to a Linux source tree}"
HERE=$(cd "$(dirname "$0")" && pwd)
CLANG=${CLANG:-clang}
BUILD=${BUILD:-$HERE/build}
GEN="$BUILD/gen"
OUT="$BUILD/bc"

mkdir -p "$GEN/asm" "$OUT"
for header in "$KERNEL_SRC"/include/asm-generic/*.h "$KERNEL_SRC"/include/uapi/asm-generic/*.h; do
	name=$(basename "$header")
	[ -e "$HERE/shim/asm/$name" ] && continue
	printf '#include <asm-generic/%s>\n' "$name" > "$GEN/asm/$name"
done

# The -f flags are the ones the kernel's Makefile sets for every file.
# -D__DISABLE_EXPORTS: EXPORT_SYMBOL() emits assembler directives that the wasm
# assembler of an unpatched LLVM rejects. Nothing here loads modules.
FLAGS="--target=wasm32-unknown-unknown -O2 -nostdinc -std=gnu11
	-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks
	-funsigned-char -fno-builtin -fno-common -fms-extensions -Wno-everything -ferror-limit=5
	-D__KERNEL__ -D__DISABLE_EXPORTS
	-include $KERNEL_SRC/include/linux/compiler-version.h
	-include $KERNEL_SRC/include/linux/kconfig.h
	-include $KERNEL_SRC/include/linux/compiler_types.h
	-I $HERE/shim -I $GEN -I $KERNEL_SRC/include -I $KERNEL_SRC/include/uapi
	-I $("$CLANG" --target=wasm32-unknown-unknown -print-resource-dir)/include"

# Headers the kernel's build system generates. They must come from here and not
# from a generated directory left in the kernel tree by another build.
mkdir -p "$GEN/generated"
echo "$(sed -n 's/^#define CONFIG_HZ //p' "$HERE/shim/generated/autoconf.h")" |
	bc -q "$KERNEL_SRC/kernel/time/timeconst.bc" > "$GEN/generated/timeconst.h"
: > "$GEN/generated/asm-offsets.h"
if [ ! -s "$GEN/generated/bounds.h" ]; then
	# kernel/bounds.c prints its constants through assembler directives, which the
	# wasm assembler does not take. Put the same constants in globals and read
	# them from the LLVM IR instead.
	cat > "$GEN/bounds-probe.c" <<'PROBE'
#define __GENERATING_BOUNDS_H
#include <linux/page-flags.h>
#include <linux/mmzone.h>
#include <linux/log2.h>
#include <linux/spinlock_types.h>
const int bound_NR_PAGEFLAGS = __NR_PAGEFLAGS;
const int bound_MAX_NR_ZONES = __MAX_NR_ZONES;
const int bound_SPINLOCK_SIZE = sizeof(spinlock_t);
const int bound_LRU_GEN_WIDTH = 0;
const int bound___LRU_REFS_WIDTH = 0;
PROBE
	"$CLANG" $FLAGS -S -emit-llvm "$GEN/bounds-probe.c" -o - |
		sed -n 's/^@bound_\([A-Za-z_]*\) = .* i32 \([0-9]*\),.*/#define \1 \2/p' > "$GEN/generated/bounds.h"
fi

# lib/crc/crc32-main.c includes a table that a host program of the kernel prints.
if [ ! -s "$GEN/crc32table.h" ]; then
	# The program includes ../../include/generated/autoconf.h, which a clean tree
	# does not have. Give it the configuration used here through an include
	# directory two levels below a copy.
	mkdir -p "$GEN/host/include/generated" "$GEN/host/lib/crc"
	cp "$HERE/shim/generated/autoconf.h" "$GEN/host/include/generated/autoconf.h"
	${HOSTCC:-cc} -O1 -I "$GEN/host/lib/crc" -o "$GEN/gen_crc32table" "$KERNEL_SRC/lib/crc/gen_crc32table.c"
	"$GEN/gen_crc32table" > "$GEN/crc32table.h"
fi

status=0
for file in "$@"; do
	name=$(basename "$file" .c)
	if "$CLANG" $FLAGS -DKBUILD_MODNAME="\"$name\"" -DKBUILD_BASENAME="\"$name\"" -DKBUILD_MODFILE="\"$file\"" \
		-c -emit-llvm "$KERNEL_SRC/$file" -o "$OUT/$name.bc" 2> "$OUT/$name.err"; then
		rm -f "$OUT/$name.err"
		echo "ok    $file"
	else
		status=1
		echo "FAIL  $file: $(grep -m1 'error' "$OUT/$name.err" | sed "s#$KERNEL_SRC/##")"
	fi
done
exit $status
