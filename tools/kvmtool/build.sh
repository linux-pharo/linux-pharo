#!/bin/sh
# Build kvmtool twice: for this machine, and as bitcode for the Linux in the
# image. It is unchanged but for a mistake (uip-use-after-free.diff).
#
#   tools/kvmtool/build.sh KVMTOOL LIBC HEADERS OUT
#
# KVMTOOL is a checkout of kvmtool at the commit of versions.lock; nothing is
# written there. LIBC is what tools/user/musl.sh made,
# HEADERS the directory where a kernel's "make ARCH=x86 headers_install" put
# include/. OUT receives lkvm-host, lkvm (bitcode), and the files of both
# builds.
#
# The first build is kvmtool's own Makefile. Every C file that it compiled
# for the host is then compiled again for the image, with the same flags for
# an x86 without 64-bit pointers. Three of its headers need an
# x86 (cpuid, mfence, an assembler file); port/ has others in their place
# and comes first in the search path. The BIOS and the small init programs are
# code for the guest's real processor and are taken as the first build made
# them.
#
#   CLANG          the compiler for bitcode (default: clang)
#   CROSS_COMPILE  for the first build, when this machine is not an x86_64
set -eu
[ $# -eq 4 ] || { echo "usage: $0 KVMTOOL LIBC HEADERS OUT" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
KVMTOOL=$(realpath "$1")
LIBC=$(realpath "$2")
HEADERS=$(realpath "$3")
mkdir -p "$4"
OUT=$(realpath "$4")
SRC=$OUT/host
BITCODE=$OUT/bitcode

if [ ! -x "$OUT/lkvm-host" ]; then
	rm -rf "$SRC"
	mkdir -p "$SRC"
	git -C "$KVMTOOL" archive HEAD | tar -x -C "$SRC"
	patch -s -d "$SRC" -p1 < "$HERE/uip-use-after-free.diff"
	# WERROR=0: newer C libraries make warnings of a few of its lines.
	make -s -C "$SRC" WERROR=0 ARCH=x86_64 CROSS_COMPILE="${CROSS_COMPILE:-}" \
		-j"$(nproc)" lkvm-static > "$OUT/host-build.log" 2>&1 ||
		{ tail "$OUT/host-build.log" >&2; exit 1; }
	cp "$SRC/lkvm-static" "$OUT/lkvm-host"
fi

# _ASM_X86_SWAB_H keeps the kernel's header from swapping bytes with an
# instruction of x86. signal.h comes first: a structure of this C library has a member __user, and
# kvmtool's linux/types.h makes a macro of that name.
rm -rf "$BITCODE"
mkdir -p "$BITCODE"
compile() {
	source_file=$1 output=$2
	shift 2
	"${CLANG:-clang}" --target=wasm32-unknown-unknown -Xclang -mlong-double-64 -O2 \
		-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
		-w -nostdinc -isystem "$LIBC/include" \
		-DCONFIG_X86 -DCONFIG_X86_32 -DCONFIG_GUEST_INIT -DCONFIG_GUEST_PRE_INIT \
		-D_FILE_OFFSET_BITS=64 -D_GNU_SOURCE -D'regparm(n)=' -D_ASM_X86_SWAB_H -DBUILD_ARCH='"x86"' -DKVMTOOLS_VERSION='"pharo"' \
		-include signal.h \
		-I"$HERE/port" -I"$SRC/include" -I"$SRC/x86/include" \
		-isystem "$HEADERS/include" \
		"$@" -c -emit-llvm "$source_file" -o "$BITCODE/$output"
}
cd "$SRC"
find . -name '*.static.o' | sort | while read -r object; do
	source=${object#./}
	source=${source%.static.o}.c
	main=
	[ "$source" != main.c ] || main=-Dmain=kvmtool_main
	compile "$source" "$(echo "${source%.c}" | tr / _).o" $main
done
compile x86/bios.c x86_bios.o
compile guest/guest_init.c guest_init.o
compile guest/guest_pre_init.c guest_pre_init.o
compile "$HERE/port/port.c" port.o
{
	echo 'char bios_rom[] = {'
	od -An -v -tu1 x86/bios/bios.bin | sed -e 's/  */,/g' -e 's/^,//' -e 's/$/,/'
	echo '};'
	echo 'const unsigned long bios_rom_length = sizeof(bios_rom);'
} > "$BITCODE/bios-rom.c"
compile "$BITCODE/bios-rom.c" bios-rom.o
"$HERE/../user/link.py" -o "$OUT/lkvm" --libc "$LIBC/lib" "$BITCODE"/*.o
# An instruction that is left would stop the program only when it gets there.
if llvm-dis "$OUT/lkvm" -o - | grep -o -E 'asm (sideeffect )?"[^"]+"' | sort | uniq -c | grep .; then
	echo "$0: kvmtool has instructions of x86 in it" >&2
	exit 1
fi
ls -l "$OUT/lkvm-host" "$OUT/lkvm"
