#!/bin/sh
# Boot the Linux that runs in a Pharo image with the compiler in it, let it
# run the commands of a directory, and bring back what it made.
#
#   tools/gcc/machine.sh ROOT THERE
#
# ROOT is a directory that becomes the machine's file system: commands, and
# the files they need (kernel.sh makes one). THERE receives the files that the
# commands send, and boot.log.
#
#   WORK      as for build.sh, whose steps fetch and inside have been run
#   PROGRAMS  which of the programs in WORK/gcc go to /bin (default: cc1 and,
#             where they exist, as, ld and ar)
#   LINUX_PHARO_MEMORY  the memory of the machine (default: 768 MiB)
#   BOOT_TIMEOUT        seconds after which it is stopped (default: 3600)
#   SAMPLES             as for tools/boot/run.sh
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/../.." && pwd)
. "$TOP/versions.lock"
WORK=$(realpath "${WORK:-$TOP/work}")
OUT=$WORK/gcc
root=$(realpath "$1")
mkdir -p "$2" "$OUT/machine"
there=$(realpath "$2")
LLVM2PHARO=${LLVM2PHARO:-$WORK/llvm2pharo}
PHARO_VM=${PHARO_VM:-$WORK/vm/pharo}
: "${LLVM2PHARO_LIBLLVM:=libLLVM.so.$CLANG_VERSION.1}"
LINUX_PHARO_MEMORY=${LINUX_PHARO_MEMORY:-805306368}
export LLVM2PHARO PHARO_VM LLVM2PHARO_LIBLLVM LINUX_PHARO_MEMORY
[ ! -d "/usr/lib/llvm-$CLANG_VERSION/bin" ] || PATH="/usr/lib/llvm-$CLANG_VERSION/bin:$PATH"

programs=${PROGRAMS:-cc1 $(cd "$OUT" && ls as ld ar 2>/dev/null || true)}
if [ ! -e "$OUT/machine/init" ]; then
	clang --target=wasm32-unknown-unknown -Xclang -mlong-double-64 -fmath-errno -O2 -nostdinc \
		-isystem "$WORK/libc/include" -c -emit-llvm "$TOP/tools/tinycc/init.c" -o "$OUT/machine/init.o"
	"$TOP/tools/user/link.py" -o "$OUT/machine/init" --libc "$WORK/libc/lib" "$OUT/machine/init.o"
fi
# A method file is made again when its program is newer.
for program in init $programs; do
	from=$OUT/$program
	[ "$program" != init ] || from=$OUT/machine/init
	[ "$OUT/method-files/$program" -nt "$from" ] || "$TOP/tools/user/method-files.sh" "$OUT/method-files" "$from"
done
if [ ! -e "$OUT/machine/vmlinux.image" ]; then
	FRAGMENTS=$HERE/machine.config "$TOP/tools/boot/build.sh" "$WORK/linux" "$OUT/machine/build" > "$OUT/logs/machine-kernel.log" 2>&1 ||
		{ tail -n 20 "$OUT/logs/machine-kernel.log"; exit 1; }
	DEBUGGING=1 "$TOP/tools/boot/run-image.sh" "$OUT/machine/build" "$OUT/machine/vmlinux.image" > "$OUT/logs/run-image.log"
	cc -O1 -o "$OUT/machine/gen_init_cpio" "$WORK/linux/scripts/gen_init_cpio.c"
fi
{
	echo "dir /dev 0755 0 0"
	echo "nod /dev/console 0600 0 0 c 5 1"
	echo "nod /dev/null 0666 0 0 c 1 3"
	echo "dir /bin 0755 0 0"
	echo "file /init $OUT/method-files/init 0755 0 0"
	for program in $programs; do echo "file /bin/$program $OUT/method-files/$program 0755 0 0"; done
	(cd "$root" && find . -mindepth 1 -type d | sort | sed 's|^\.\(.*\)|dir \1 0755 0 0|')
	(cd "$root" && find . -type f | sort | sed "s|^\.\(.*\)|file \1 $root\1 0644 0 0|")
} > "$OUT/machine/initramfs.list"
"$OUT/machine/gen_init_cpio" "$OUT/machine/initramfs.list" > "$OUT/machine/initramfs.cpio"
ls -l "$OUT/machine/initramfs.cpio" "$OUT/method-files"
INITRD=$OUT/machine/initramfs.cpio CODE_SIZE=${CODE_SIZE:-64m} timeout "${BOOT_TIMEOUT:-3600}" \
	"$TOP/tools/boot/run.sh" "$OUT/machine/vmlinux.image" console=pharo > "$there/boot.log" 2>&1 || echo "the machine ended with $?"
grep -v -E '^[A-Za-z0-9+/]{70,}=*$' "$there/boot.log" | tail -n "${LINES_SHOWN:-40}" | cut -c1-300
python3 -I "$TOP/tools/tinycc/receive.py" "$there/boot.log" "$there"
