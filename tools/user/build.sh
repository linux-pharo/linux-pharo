#!/bin/sh
# Compile the programs of this directory to executables for the Pharo
# machine and, when a kernel tree is given, pack one into an initramfs.
#
#   tools/user/build.sh OUT
#
#   CLANG   the compiler (default: clang). It needs the wasm32 target, whose
#           triple the project borrows; nothing is linked.
#   MUSL    a C library built by musl.sh (its PREFIX). When set, the
#           programs that need one are built too, each joined with the
#           library by link.py: hello, signals, jump, spawn, fork, fault,
#           threads, replace (with first and second, which it starts),
#           alarm, echo, and tests, which runs the others.
#   LINUX   a Linux source tree. When set, OUT/initramfs.cpio is written with
#           the tree's own scripts/gen_init_cpio.c: /dev/console, /init and,
#           next to the small init, the programs with a C library; the
#           small init becomes /tests when it is done.
#   BUSYBOX a busybox built by busybox.sh (its OUT). When set, the
#           initramfs of the small init also gets /bin/busybox, a link for
#           each of its commands, /proc to mount on, and /shell, the
#           script shell.sh; /tests then runs the script and a shell.
#   BUSYBOX_FORK  a second busybox, built by busybox.sh with
#           busybox-fork.config (its OUT). When set with BUSYBOX, the
#           initramfs also gets /bin/busybox-fork, /bin/ash and the
#           commands that the first one does not have as links to it,
#           and /forks and /faults, the scripts forks.sh and faults.sh,
#           which /tests runs.
#   MRUBY   mruby built by mruby.sh (its OUT). When set together with
#           BUSYBOX, the initramfs also gets /bin/mruby and /bin/mirb.
#   INIT    the program that becomes /init: init (default) or one of
#           the others
#   METHOD_FILES  when set to 1, the initramfs holds every program as a
#           method file instead of bitcode (method-files.sh; needs
#           LLVM2PHARO, a checkout of llvm2pharo). The method files are
#           left in OUT/method-files.
#
# An executable is LLVM bitcode, which the machine executes when the image
# holds the translator, or a method file made from it, which every image
# executes.
set -eu
[ $# -eq 1 ] || { echo "usage: $0 OUT" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
OUT=$(cd "$1" && pwd)
INIT=${INIT:-init}
PROGRAMS="hello signals jump spawn fork fault threads replace first second alarm echo tests"

# The kernel's own three -f flags, so that user code is the same C dialect, and a
# long double that is a double, as in the C library (musl.sh). With -fmath-errno
# a call of pow or sin stays a call of the C library's function, where clang
# would otherwise write an LLVM intrinsic that the translator does not compute.
compile() {
	"${CLANG:-clang}" --target=wasm32-unknown-unknown -Xclang -mlong-double-64 -fmath-errno -O2 \
		-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
		-Wall -Wextra -c -emit-llvm "$@"
}
compile -ffreestanding -nostdlib "$HERE/init.c" -o "$OUT/init"
echo "$OUT/init"

if [ -n "${MUSL:-}" ]; then
	MUSL=$(realpath "$MUSL")
	for program in $PROGRAMS; do
		compile -nostdinc -isystem "$MUSL/include" "$HERE/$program.c" -o "$OUT/$program.o"
		"$HERE/link.py" -o "$OUT/$program" --libc "$MUSL/lib" "$OUT/$program.o"
		echo "$OUT/$program"
	done
fi
[ -e "$OUT/$INIT" ] || { echo "no $INIT was built (all but init need MUSL)" >&2; exit 2; }

[ -n "${LINUX:-}" ] || exit 0
# Where the initramfs takes its executables from: as compiled, or as method files.
BIN=$OUT
BUSYBOX_BIN=${BUSYBOX:+$(realpath "$BUSYBOX")}
# The second busybox under a name of its own, so that both can be in one
# directory of method files.
if [ -n "${BUSYBOX_FORK:-}" ]; then
	cp "$(realpath "$BUSYBOX_FORK")/busybox" "$OUT/busybox-fork"
	BUSYBOX_FORK_BIN=$OUT
fi
if [ "${METHOD_FILES:-}" = 1 ]; then
	BIN=$OUT/method-files
	set -- "$OUT/$INIT"
	if [ "$INIT" = init ] && [ -n "${MUSL:-}" ]; then
		for program in $PROGRAMS; do set -- "$@" "$OUT/$program"; done
		[ -z "${BUSYBOX:-}" ] || set -- "$@" "$BUSYBOX_BIN/busybox"
		[ -z "${BUSYBOX_FORK:-}" ] || set -- "$@" "$BUSYBOX_FORK_BIN/busybox-fork"
	fi
	"$HERE/method-files.sh" "$BIN" "$@"
	[ -z "${BUSYBOX:-}" ] || BUSYBOX_BIN=$BIN
	[ -z "${BUSYBOX_FORK:-}" ] || BUSYBOX_FORK_BIN=$BIN
fi
"${HOSTCC:-cc}" -O1 -o "$OUT/gen_init_cpio" "$LINUX/scripts/gen_init_cpio.c"
cat > "$OUT/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
file /init $BIN/$INIT 0755 0 0
LIST
if [ "$INIT" = init ] && [ -n "${MUSL:-}" ]; then
	for program in $PROGRAMS; do
		echo "file /$program $BIN/$program 0755 0 0" >> "$OUT/initramfs.list"
	done
	if [ -n "${BUSYBOX:-}" ]; then
		BUSYBOX=$(realpath "$BUSYBOX")
		{
			# busybox.links names /bin/ls, /usr/bin/..., one per line.
			sed 's|/[^/]*$||' "$BUSYBOX/busybox.links" | sort -u | while read -r directory; do
				while [ -n "$directory" ]; do
					echo "dir $directory 0755 0 0"
					directory=${directory%/*}
				done
			done | sort -u
			echo "dir /bin 0755 0 0"
			echo "dir /proc 0755 0 0"
			echo "file /bin/busybox $BUSYBOX_BIN/busybox 0755 0 0"
			sed 's|.*|slink & /bin/busybox 0777 0 0|' "$BUSYBOX/busybox.links"
			echo "file /shell $HERE/shell.sh 0755 0 0"
			if [ -n "${MRUBY:-}" ]; then
				for program in mruby mirb; do
					echo "file /bin/$program $(realpath "$MRUBY")/$program 0755 0 0"
				done
			fi
			if [ -n "${BUSYBOX_FORK:-}" ]; then
				# ash gives a command in the background /dev/null to read from.
				echo "nod /dev/null 0666 0 0 c 1 3"
				echo "file /bin/busybox-fork $BUSYBOX_FORK_BIN/busybox-fork 0755 0 0"
				echo "slink /bin/ash /bin/busybox-fork 0777 0 0"
				# Its commands that the first one does not have, such as wc.
				grep -v -x -F -f "$BUSYBOX/busybox.links" "$BUSYBOX_FORK/busybox.links" |
					sed 's|.*|slink & /bin/busybox-fork 0777 0 0|'
				echo "file /forks $HERE/forks.sh 0755 0 0"
				echo "file /faults $HERE/faults.sh 0755 0 0"
			fi
		} | awk '!seen[$0]++' >> "$OUT/initramfs.list"
	fi
fi
"$OUT/gen_init_cpio" "$OUT/initramfs.list" > "$OUT/initramfs.cpio"
echo "$OUT/initramfs.cpio"
