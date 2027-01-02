# Shared by the scripts of this directory. Source it, do not run it. It
# expects the kernel and the sources that build.sh has fetched and built.
#
#   WORK   build.sh's directory (default: work in this checkout)
#   OUT    where the output goes (default: WORK/threads)
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HERE=$ROOT/checks/threads
. "$ROOT/versions.lock"
WORK=$(realpath "${WORK:-$ROOT/work}")
mkdir -p "${OUT:-$WORK/threads}"
OUT=$(realpath "${OUT:-$WORK/threads}")
llvm=/usr/lib/llvm-$CLANG_VERSION
[ ! -d "$llvm/bin" ] || PATH=$llvm/bin:$PATH
if [ -z "${LLVM2PHARO_LIBLLVM:-}" ] && [ -e "$llvm/lib/libLLVM.so.$CLANG_VERSION.1" ]; then
	export LLVM2PHARO_LIBLLVM="$llvm/lib/libLLVM.so.$CLANG_VERSION.1"
fi
export LLVM="${LLVM:-1}" LLVM2PHARO="${LLVM2PHARO:-$WORK/llvm2pharo}" PHARO_VM="${PHARO_VM:-$WORK/vm/pharo}"
[ -e "$WORK/build/vmlinux.bc" ] || { echo "no kernel in $WORK/build: run ./build.sh fetch and ./build.sh build first" >&2; exit 3; }

MUSL=$OUT/musl
[ -e "$MUSL/lib/libc.a" ] || "$ROOT/tools/user/musl.sh" "$WORK/musl-pharo" "$MUSL" > "$OUT/musl.log"
# How a program for this machine is compiled: tools/user/build.sh.
INSIDE="--target=wasm32-unknown-unknown -Xclang -mlong-double-64 -fmath-errno -fno-strict-overflow
	-fno-strict-aliasing -fno-delete-null-pointer-checks -emit-llvm -nostdinc -isystem $MUSL/include"

link_inside() { # OUTPUT FILE...
	output=$1
	shift
	"$ROOT/tools/user/link.py" -o "$output" --libc "$MUSL/lib" "$@" 2> "$output.link" || { cat "$output.link" >&2; exit 1; }
}

boot() { # LIST LOG SECONDS: start the kernel with the files of the list
	cc -O1 -o "$OUT/gen_init_cpio" "$WORK/linux/scripts/gen_init_cpio.c"
	"$OUT/gen_init_cpio" "$1" > "$1.cpio"
	INITRD=$1.cpio timeout "$3" "$ROOT/tools/boot/boot.sh" "$WORK/build" console=pharo < /dev/null > "$2" 2>&1 || true
}
