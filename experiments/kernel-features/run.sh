#!/bin/sh
# How far does a kernel with more features get? For each name: configure the
# kernel with the fragment of that name on top of tinyconfig, compile it to
# vmlinux.bc, translate all of it, boot it with a small init that asks for
# the features (probe.c), and make a run image to weigh it.
#
#   LLVM2PHARO=/path/to/llvm2pharo MUSL=/path/to/musl-pharo \
#       experiments/kernel-features/run.sh KERNEL WORK NAME...
#
# KERNEL and MUSL are checkouts of the kernel and C library forks at the
# commits of versions.lock; WORK receives everything. A NAME is
#
#   base      tinyconfig, what the project boots
#   FILE      fragments/FILE.config on top of it
#   A+B       several fragments on top of each other
#   all       every fragment
#   large     arch/x86/configs/x86_64_defconfig of the same kernel, with
#             modules built in, reduced by Kconfig to what this machine
#             has; every fragment on top
#   yes       allyesconfig without tests: everything Kconfig offers, to
#             find what the translator does not know; how it boots matters less
#
# The results are in WORK/NAME: result.json (what report.py makes a table
# of), config, not-taken.txt (lines of the fragments that Kconfig refused),
# build.log, boot.log, and the build itself in build/. Needs what build.sh
# of this repository needs, and mke2fs. A kernel that does not build or boot
# is a result: the exit status is 0 when every name has a result.json.
#
#   PHARO_VM            the Pharo VM launcher (default: llvm2pharo's own)
#   LINUX_PHARO_MEMORY  linear memory in bytes (default here: 128 MiB)
#   BOOT_TIMEOUT        seconds for translation and boot (default: 900)
#   RUN_IMAGE           set to nothing to skip the run image
#   COMMAND_LINE        the kernel's command line (default: console=pharo)
#   JOBS                parallel jobs of the build (default: all CPUs)
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}" "${MUSL:?set MUSL to a checkout of musl-pharo}"
[ $# -ge 3 ] || { sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p}' "$0" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
KERNEL=$(realpath "$1")
mkdir -p "$2"
WORK=$(realpath "$2")
shift 2
export LLVM="${LLVM:-1}"
export LINUX_PHARO_MEMORY="${LINUX_PHARO_MEMORY:-134217728}"

# The root file system is the same for every kernel: /init, the probe under
# the name the small init starts, and two disks for the block layer to mount.
make_initrd() {
	user=$WORK/user
	[ ! -e "$user/initramfs-features.cpio" ] || return 0
	"$ROOT/tools/user/musl.sh" "$MUSL" "$WORK/libc" > /dev/null
	MUSL=$WORK/libc LINUX=$KERNEL "$ROOT/tools/user/build.sh" "$user" > /dev/null
	clang --target=wasm32-unknown-unknown -O2 -fno-strict-overflow -fno-strict-aliasing \
		-fno-delete-null-pointer-checks -Wall -c -emit-llvm -nostdinc -isystem "$WORK/libc/include" \
		"$HERE/probe.c" -o "$user/probe.o"
	"$ROOT/tools/user/link.py" -o "$user/probe" --libc "$WORK/libc/lib" "$user/probe.o"
	mkdir -p "$user/disk"
	echo "a file on a disk" > "$user/disk/readme"
	mke2fs -q -F -t ext2 -b 1024 -d "$user/disk" "$user/ext2.img" 256k
	mke2fs -q -F -t ext4 -b 1024 -J size=1 -d "$user/disk" "$user/ext4.img" 3m
	cat > "$user/features.list" <<-LIST
		dir /dev 0755 0 0
		nod /dev/console 0600 0 0 c 5 1
		file /init $user/init 0755 0 0
		file /tests $user/probe 0755 0 0
		file /ext2.img $user/ext2.img 0644 0 0
		file /ext4.img $user/ext4.img 0644 0 0
	LIST
	"$user/gen_init_cpio" "$user/features.list" > "$user/initramfs-features.cpio"
}

kernel_make() {
	make -C "$KERNEL" ARCH=pharo O="$out/build" "$@"
}

configure() {
	mkdir -p "$out/build"
	: > "$out/wanted.txt"
	case "$1" in
		base) ;;
		all | large) cat "$HERE"/fragments/*.config > "$out/wanted.txt" ;;
		*) for part in $(echo "$1" | tr '+' ' '); do cat "$HERE/fragments/$part.config"; done > "$out/wanted.txt" ;;
	esac
	if [ "$1" = yes ]; then
		cat "$KERNEL/arch/pharo/configs/tiny.config" "$HERE/yes.config" > "$out/wanted.txt"
		KCONFIG_ALLCONFIG="$out/wanted.txt" kernel_make allyesconfig
	elif [ "$1" = large ]; then
		{
			sed 's/=m$/=y/' "$KERNEL/arch/x86/configs/x86_64_defconfig"
			cat "$KERNEL/arch/pharo/configs/tiny.config" "$out/wanted.txt"
			echo '# CONFIG_MODULES is not set'
			echo '# CONFIG_WERROR is not set'
		} > "$out/build/.config"
	else
		kernel_make -s tinyconfig
		cat "$out/wanted.txt" >> "$out/build/.config"
	fi
	kernel_make olddefconfig
	cp "$out/build/.config" "$out/config"
	grep '^CONFIG' "$out/wanted.txt" | sort -u | grep -v -x -F -f "$out/config" > "$out/not-taken.txt" || true
}

# Each line of the console with the seconds since the start in front.
stamp() {
	python3 -u -c '
import sys, time
start = time.time()
for line in iter(sys.stdin.buffer.readline, b""):
    sys.stdout.buffer.write(b"%8.3f " % (time.time() - start) + line)
    sys.stdout.buffer.flush()'
}

one() {
	name=$1
	out=$WORK/$name
	mkdir -p "$out"
	echo "== $name"
	configure "$name" > "$out/configure.log" 2>&1 || { tail -n 5 "$out/configure.log"; return 0; }
	started=$(date +%s)
	# -k: one round names every file that does not compile.
	MAKEFLAGS=-k "$ROOT/tools/boot/build.sh" "$KERNEL" "$out/build" > "$out/build.log" 2>&1 || true
	echo $(( $(date +%s) - started )) > "$out/build.seconds"
	bitcode=$out/build/vmlinux.bc
	if [ -e "$bitcode" ]; then
		stat -c %s "$bitcode" > "$out/bitcode.bytes"
		# What the module declares and leaves undefined, and assembler at file level.
		llvm-dis "$bitcode" -o - | grep -E '^declare |^@.* = external |^module asm ' > "$out/undefined.ll" || true
		cp "$out/build/arch/pharo/kernel/vmlinux.sections" "$out/"
		{ INITRD="$WORK/user/initramfs-features.cpio" timeout "${BOOT_TIMEOUT:-900}" \
			"$ROOT/tools/boot/boot.sh" "$out/build" "${COMMAND_LINE:-console=pharo}" < /dev/null 2>&1 ||
			echo "boot.sh ended with $?"; } | stamp > "$out/boot.log"
		if [ -n "${RUN_IMAGE-yes}" ]; then
			"$ROOT/tools/boot/run-image.sh" "$out/build" "$out/build/run/vmlinux.image" > "$out/run-image.log" 2>&1 || true
			stat -c '%n %s' "$out"/build/run/vmlinux.* > "$out/image.bytes" 2> /dev/null || true
		fi
	fi
	"$HERE/report.py" --collect "$out"
}

make_initrd
for name in "$@"; do one "$name"; done
missing=0
for name in "$@"; do
	[ -e "$WORK/$name/result.json" ] || { echo "no result for $name"; missing=1; }
done
"$HERE/report.py" "$WORK" || true
exit $missing
