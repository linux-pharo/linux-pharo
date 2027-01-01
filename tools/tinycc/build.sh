#!/bin/sh
# Compile a Linux kernel inside the Linux that runs in a Pharo image.
#
#   tools/tinycc/build.sh [fetch|build|boot|qemu|all]      (default: all)
#
#   fetch   get what versions.lock in this directory names: TinyCC, Linux
#           2.4.26 and the two parts of TCCBOOT; check their checksums and
#           apply the patches
#   build   compile TinyCC, as it was released, to a program for the Pharo
#           machine and to one for this computer, both with i386 as the
#           target; make the initramfs with the sources; make a run image
#   boot    boot that image. Its /init compiles hello.c, four other files and
#           then the kernel, 257 files in one command, and prints what came
#           out as text. Each file is compared with what the same compiler
#           makes of the same source on this computer: not a byte may differ
#   qemu    start the kernel that was compiled there on an emulated PC, with
#           hello, compiled there as well, as its first program
#
#   WORK     the directory that the build.sh at the top of this repository
#            has filled with its steps fetch and build (default: ./work)
#   LINUX_PHARO_MEMORY  the memory of the machine, in bytes (default: 64 MiB,
#            which is enough)
#   TINYCC_CFLAGS  more options for clang when it compiles TinyCC for the
#            Pharo machine, to try what they do to its speed
#   SAMPLES  a file for a report of where the time went (tools/boot/run.sh)
#   BOOT_TIMEOUT  seconds after which the boot is stopped (default: 1800)
#   CROSS    the prefix of binutils and cpp for i386, for qemu
#            (default: i686-linux-gnu- where that exists, or else none)
#
# Needs what ./build.sh needs, and bzip2, xz and patch; for the step qemu,
# qemu-system-i386 and binutils for i386. Exit status: 0 when everything was
# the same and the kernel started, 1 when not, 3 when something is missing.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/../.." && pwd)
. "$TOP/versions.lock"
. "$HERE/versions.lock"
step=${1:-all}
WORK=$(realpath "${WORK:-$TOP/work}")
OUT=$WORK/tinycc
LLVM2PHARO=${LLVM2PHARO:-$WORK/llvm2pharo}
PHARO_VM=${PHARO_VM:-$WORK/vm/pharo}
export LLVM2PHARO PHARO_VM
[ ! -d "/usr/lib/llvm-$CLANG_VERSION/bin" ] || PATH="/usr/lib/llvm-$CLANG_VERSION/bin:$PATH"
if [ -z "${LLVM2PHARO_LIBLLVM:-}" ] && [ -e "/usr/lib/llvm-$CLANG_VERSION/lib/libLLVM.so.$CLANG_VERSION.1" ]; then
	export LLVM2PHARO_LIBLLVM="/usr/lib/llvm-$CLANG_VERSION/lib/libLLVM.so.$CLANG_VERSION.1"
fi
FILES="hello.elf sched.o tccpp.o tccelf.o i386-asm.o kernel.bin"

stop() { echo "tools/tinycc/build.sh: $*" >&2; exit 3; }

get() { # URL SHA256: into OUT/fetched
	file=$OUT/fetched/${1##*/}
	mkdir -p "$OUT/fetched"
	if ! echo "$2  $file" | sha256sum --check --status 2>/dev/null; then
		echo "fetching $1"
		curl --fail --silent --show-error --location --retry 3 -o "$file" "$1" || stop "could not fetch $1"
		echo "$2  $file" | sha256sum --check --quiet || stop "$file does not match its checksum"
	fi
}

fetch() {
	get "$TINYCC_URL" "$TINYCC_SHA256"
	get "$LINUX24_URL" "$LINUX24_SHA256"
	get "$TCCBOOT_URL" "$TCCBOOT_SHA256"
	get "$TCCBOOT_CD_URL" "$TCCBOOT_CD_SHA256"
	rm -rf "$OUT/tcc-0.9.27" "$OUT/linux-2.4.26" "$OUT/tccboot"
	tar -xjf "$OUT/fetched/tcc-0.9.27.tar.bz2" -C "$OUT"
	tar -xJf "$OUT/fetched/linux-2.4.26.tar.xz" -C "$OUT"
	tar -xzf "$OUT/fetched/tccboot-0.1.tar.gz" -C "$OUT"
	patch -s -p1 -d "$OUT/linux-2.4.26" < "$OUT/tccboot/linux-2.4.26-tcc.patch"
	patch -s -p1 -d "$OUT/linux-2.4.26" < "$HERE/linux-2.4.26.patch"
	[ -e "$OUT/linux-2.4.26/include/asm" ] || ln -s asm-i386 "$OUT/linux-2.4.26/include/asm"
}

build() {
	[ -d "$OUT/linux-2.4.26" ] || stop "nothing in $OUT: run '$0 fetch' first"
	[ -e "$WORK/build/vmlinux.bc" ] || stop "no kernel in $WORK/build: run './build.sh build' first"
	rm -rf "$OUT/root" "$OUT/config" "$OUT/method-files"
	mkdir -p "$OUT/root/bin" "$OUT/root/tcc" "$OUT/config"

	# The compiler for this computer. Without -fsigned-char it writes wrong
	# instructions when it runs on arm64, where a plain char is unsigned.
	(cd "$OUT/tcc-0.9.27" && ./configure --enable-cross --extra-cflags="-O2 -fsigned-char -w" > /dev/null &&
		make -s i386-tcc > "$OUT/tcc.log" 2>&1) || stop "TinyCC did not build for this computer: $OUT/tcc.log"

	# The compiler for the Pharo machine. __linux__ is what it defines for the
	# programs it compiles, if it was defined when it was compiled itself.
	CLANG=clang "$TOP/tools/user/musl.sh" "$WORK/musl-pharo" "$WORK/libc" > /dev/null
	echo '#define TCC_VERSION "0.9.27"' > "$OUT/config/config.h"
	compile() {
		clang --target=wasm32-unknown-unknown -O2 \
			-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
			-nostdinc -isystem "$WORK/libc/include" -c -emit-llvm "$@"
	}
	sources=$OUT/config/source
	mkdir "$sources"
	cp "$OUT"/tcc-0.9.27/*.[ch] "$OUT"/tcc-0.9.27/*.def "$sources"
	cp "$OUT/config/config.h" "$sources"
	# shellcheck disable=SC2086  # several options
	compile -w ${TINYCC_CFLAGS:-} -D__linux__ -DONE_SOURCE=1 -DTCC_TARGET_I386 -DCONFIG_TCC_STATIC \
		-DCONFIG_TCCDIR='"/usr/lib/tcc"' -DCONFIG_SYSROOT='""' "$sources/tcc.c" -o "$OUT/tcc.o"
	compile -Wall -Wextra "$HERE/strtod.c" -o "$OUT/strtod.o"
	compile -Wall -Wextra "$HERE/init.c" -o "$OUT/init.o"
	"$TOP/tools/user/link.py" -o "$OUT/tcc" --libc "$WORK/libc/lib" "$OUT/tcc.o" "$OUT/strtod.o"
	"$TOP/tools/user/link.py" -o "$OUT/init" --libc "$WORK/libc/lib" "$OUT/init.o"
	"$TOP/tools/user/method-files.sh" "$OUT/method-files" "$OUT/init" "$OUT/tcc"

	# What it compiles: hello.c, parts of itself (one file of TinyCC has
	# constants of the type long double, which it compiles only on a PC), and
	# the kernel.
	cp "$OUT/method-files/init" "$OUT/root/init"
	cp "$OUT/method-files/tcc" "$OUT/root/bin/tcc"
	cp "$HERE/hello.c" "$OUT/root/hello.c"
	cp -r "$sources/." "$OUT/root/tcc"
	cp -r "$OUT/tcc-0.9.27/include" "$OUT/root/tcc/include"
	cp -rL "$WORK/libc/include" "$OUT/root/tcc/libc"
	printf '%s\n' '-nostdinc -Iinclude -Ilibc -I. -D__builtin_va_list=char* -DONE_SOURCE=0' \
		'-DTCC_TARGET_I386 -DCONFIG_TCC_STATIC -DCONFIG_TCCDIR="\"/usr/lib/tcc\""' \
		'-DCONFIG_SYSROOT="\"\""' > "$OUT/root/tcc/self.args"
	python3 -I "$HERE/tree.py" "$OUT/fetched/tccboot.iso" "$OUT/linux-2.4.26" \
		"$OUT/tcc-0.9.27/include" "$OUT/root/linux"
	cp "$HERE/commands" "$OUT/root/commands"
	cc -O1 -o "$OUT/gen_init_cpio" "$WORK/linux/scripts/gen_init_cpio.c"
	{
		echo "dir /dev 0755 0 0"
		echo "nod /dev/console 0600 0 0 c 5 1"
		(cd "$OUT/root" && find . -mindepth 1 -type d | sort | sed 's|^\.\(.*\)|dir \1 0755 0 0|')
		(cd "$OUT/root" && find . -type f | sort | sed "s|^\.\(.*\)|file \1 $OUT/root\1 0755 0 0|")
	} > "$OUT/initramfs.list"
	"$OUT/gen_init_cpio" "$OUT/initramfs.list" > "$OUT/initramfs.cpio"

	DEBUGGING=1 \
		"$TOP/tools/boot/run-image.sh" "$WORK/build" "$OUT/vmlinux.image" > "$OUT/run-image.log"
	ls -l "$OUT/initramfs.cpio" "$OUT/vmlinux.image"
}

# The same commands on this computer, in the same directories but for "/".
reference() {
	tcc=$OUT/tcc-0.9.27/i386-tcc
	rm -rf "$OUT/here"
	mkdir "$OUT/here"
	cd "$OUT/root"
	while read -r word rest; do
		case "$word" in
			cd) cd "$OUT/root$rest" ;;
			/bin/tcc)
				# An output at the root of the file system is moved, also one that a file of arguments names.
				set --
				for argument in $rest; do
					case "$argument" in
						@*) sed "s|-o /|-o $OUT/here/|" "${argument#@}" > "$OUT/here/arguments"; argument=@$OUT/here/arguments ;;
						/*) argument=$OUT/here$argument ;;
					esac
					set -- "$@" "$argument"
				done
				"$tcc" "$@" 2> "$OUT/here/messages" || { cat "$OUT/here/messages"; exit 1; } ;;
		esac
	done < "$HERE/commands"
}

boot() {
	[ -e "$OUT/vmlinux.image" ] || stop "no run image in $OUT: run '$0 build' first"
	rm -rf "$OUT/there"
	INITRD=$OUT/initramfs.cpio SAMPLES=${SAMPLES:-} timeout "${BOOT_TIMEOUT:-1800}" \
		"$TOP/tools/boot/run.sh" "$OUT/vmlinux.image" console=pharo > "$OUT/boot.log" 2>&1 || true
	grep -a -e '^build: /' -e '^\[pharo\]' "$OUT/boot.log" || true
	python3 -I "$HERE/receive.py" "$OUT/boot.log" "$OUT/there" > /dev/null || true
	(reference)
	failed=0
	for file in $FILES; do
		if cmp "$OUT/here/$file" "$OUT/there/$file"; then
			echo "the same: $file, $(wc -c < "$OUT/there/$file") bytes"
		else
			echo "NOT the same: $file"
			failed=1
		fi
	done
	return $failed
}

qemu() {
	command -v qemu-system-i386 > /dev/null || stop "missing: qemu-system-i386"
	[ -e "$OUT/there/kernel.bin" ] || stop "no kernel in $OUT/there: run '$0 boot' first"
	if [ -z "${CROSS+set}" ]; then
		CROSS=
		! command -v i686-linux-gnu-as > /dev/null || CROSS=i686-linux-gnu-
	fi
	# The two small pieces that a PC starts: the boot sector, of which only the
	# table at its end is used, and the setup code. They are 16-bit code for
	# the GNU assembler, and the kernel's own build wraps them the same way.
	source=$OUT/linux-2.4.26
	for part in bootsect setup; do
		"${CROSS}cpp" -traditional -I"$OUT/root/linux/include" -I"$source/include" -D__KERNEL__ -D__ASSEMBLY__ \
			-D__BIG_KERNEL__ -DSVGA_MODE=NORMAL_VGA "$source/arch/i386/boot/$part.S" -o "$OUT/$part.s"
		"${CROSS}as" --32 -o "$OUT/$part.o" "$OUT/$part.s" 2> /dev/null
		"${CROSS}ld" -m elf_i386 -Ttext 0 -s --oformat binary -e 0 -o "$OUT/$part" "$OUT/$part.o"
	done
	python3 -I "$HERE/bzimage.py" "$OUT/bootsect" "$OUT/setup" "$OUT/there/kernel.bin" "$OUT/bzImage"
	python3 -I "$HERE/romfs.py" "$OUT/there/hello.elf" "$OUT/root.romfs"
	timeout 120 qemu-system-i386 -m 64 -kernel "$OUT/bzImage" -initrd "$OUT/root.romfs" -display none \
		-append "console=ttyS0 root=/dev/ram panic=1" -no-reboot -serial "file:$OUT/qemu.log" || true
	head -n 1 "$OUT/qemu.log"
	tail -n 6 "$OUT/qemu.log"
	grep -q '^Linux version 2\.4\.26 (linux@pharo) (TinyCC 0\.9\.27, in a Pharo image)' "$OUT/qemu.log" &&
		grep -q '^compiled by TinyCC inside a Pharo image' "$OUT/qemu.log" || {
		echo "the kernel did not get to its first program; the log is $OUT/qemu.log"
		return 1
	}
}

mkdir -p "$OUT"
case "$step" in
	fetch | build | boot | qemu) $step ;;
	all) fetch; build; boot; qemu ;;
	*) sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p}' "$0" >&2; exit 2 ;;
esac
