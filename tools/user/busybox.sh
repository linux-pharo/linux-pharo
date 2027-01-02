#!/bin/sh
# Build busybox for the Pharo machine: its objects are LLVM bitcode, and
# link.py joins them with the C library into one executable.
#
#   tools/user/busybox.sh BUSYBOX MUSL OUT
#
# BUSYBOX is the source of busybox, unchanged, and is not written to. MUSL
# is a C library built by musl.sh (its PREFIX). OUT receives the build
# (OUT/build), the program (OUT/busybox) and the list of the names it
# answers to (OUT/busybox.links). The configuration is busybox's
# allnoconfig plus busybox.config next to this script: the hush shell,
# built for a kernel without an MMU, and a few commands.
#
#   CONFIG    another file in place of busybox.config, for a second
#             busybox: busybox-fork.config has the ash shell, built for
#             a kernel with fork
#   CLANG     the compiler (default: clang). It needs the wasm32 target.
#   HOSTCC    a compiler for the build's own tools (default: cc)
#   LLVM_AR, LLVM_LINK  (default: llvm-ar, llvm-link)
#   FRAGMENTS files with options to put on top of that configuration,
#             separated by spaces (default: none)
#   KERNEL_HEADERS  the include/ of the kernel's headers_install, for the
#             commands that need them, such as ip (default: none)
#   JOBS      parallel jobs (default: the number of CPUs)
set -eu
[ $# -eq 3 ] || { echo "usage: $0 BUSYBOX MUSL OUT" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
BUSYBOX=$(realpath "$1")
MUSL=$(realpath "$2")
mkdir -p "$3/build"
OUT=$(realpath "$3")
BUILD=$OUT/build

run() {
	make -C "$BUSYBOX" O="$BUILD" HOSTCC="${HOSTCC:-cc}" "$@"
}

if [ ! -e "$BUILD/.config" ]; then
	run allnoconfig > "$OUT/config.log" 2>&1
	# The list is split at its spaces.
	cat "${CONFIG:-$HERE/busybox.config}" ${FRAGMENTS:-} | while IFS= read -r line; do
		case "$line" in
			CONFIG_*=*) key=${line%%=*} ;;
			'# CONFIG_'*' is not set') key=${line#\# }; key=${key%% *} ;;
			*) continue ;;
		esac
		sed -i "/^# $key is not set\$/d;/^$key=/d" "$BUILD/.config"
		echo "$line" >> "$BUILD/.config"
	done
	yes "" | run oldconfig >> "$OUT/config.log" 2>&1
fi

# busybox joins some objects with "ld -r". For bitcode that is llvm-link,
# which takes none of the linker's options.
cat > "$OUT/ld" <<LD
#!/bin/sh
out=
files=
while [ \$# -gt 0 ]; do
	case "\$1" in
		-o) out=\$2; shift ;;
		-*) ;;
		*) files="\$files \$1" ;;
	esac
	shift
done
exec "${LLVM_LINK:-llvm-link}" -o "\$out" \$files
LD
chmod +x "$OUT/ld"

# The last step of busybox's make links a program for a machine with a
# linker, which this one is not; that step fails and everything before
# it has to succeed.
run -k -j"${JOBS:-$(nproc)}" CC="${CLANG:-clang} --target=wasm32-unknown-unknown -Xclang -mlong-double-64 -fmath-errno" \
	CONFIG_EXTRA_CFLAGS="-emit-llvm -nostdinc -isystem $MUSL/include${KERNEL_HEADERS:+ -isystem $KERNEL_HEADERS}" \
	LD="$OUT/ld" AR="${LLVM_AR:-llvm-ar}" STRIP=true SKIP_STRIP=y > "$OUT/make.log" 2>&1 || true
if grep ' error: ' "$OUT/make.log" | grep -v -q 'cannot be used when linking'; then
	echo "busybox did not compile; the errors in $OUT/make.log:" >&2
	grep ' error: ' "$OUT/make.log" | grep -v 'cannot be used when linking' | head -n 20 | cut -c1-300 >&2
	exit 1
fi
run busybox.links >> "$OUT/make.log" 2>&1
cp "$BUILD/busybox.links" "$OUT/busybox.links"

# Every object that is bitcode: the build's own tools and a few assembly
# files for other machines are not. built-in.o repeats what it was joined from.
objects=$(find "$BUILD" -name '*.o' ! -name built-in.o | sort | while read -r object; do
	if [ "$(head -c 2 "$object" | tr -d '\0')" = BC ]; then echo "$object"; fi
done)
[ -n "$objects" ] || { echo "busybox compiled nothing; see $OUT/make.log" >&2; exit 1; }
# shellcheck disable=SC2086
"$HERE/link.py" -o "$OUT/busybox" --libc "$MUSL/lib" $objects 2> "$OUT/link.log" || { cat "$OUT/link.log" >&2; exit 1; }
missing=$(sed -n 's/^left to the machine: //p' "$OUT/link.log" | tr ' ' '\n' | grep -v -x -e '__pharo_.*' -e memcpy -e memmove -e memset || true)
if [ -n "$missing" ]; then
	echo "busybox needs what nothing defines:" $missing >&2
	exit 1
fi
ls -l "$OUT/busybox"
