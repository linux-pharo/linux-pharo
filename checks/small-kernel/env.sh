# Shared by check.sh and measure.sh. Source it, do not run it.
#
#   LLVM2PHARO   a checkout of llvm2pharo (required)
#   PHARO_VM     the Pharo VM launcher (default: llvm2pharo's build/vm/pharo)
#   PHARO_IMAGE  the Pharo image, never modified
#                (default: llvm2pharo's build/image/Pharo.image)
#   CODE_SIZE    the room for the JIT's machine code (default: 8m;
#                tools/boot/run.sh says why)
#   BUILD        where everything is written (default: build/ in this directory)
#   CLANG, LLVM_LINK  the compiler and the bitcode linker (default: clang, llvm-link)
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")
BUILD=${BUILD:-$HERE/build}
PHARO_VM=${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}
PHARO_IMAGE=${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}
mkdir -p "$BUILD"
BUILD=$(realpath "$BUILD")
export LLVM2PHARO_ROOT="$LLVM2PHARO"
export LINUX_PHARO_SRC="$HERE/../../src"
export LINUX_PHARO_SMALL_KERNEL="$BUILD"

pharo() {
	image=$1
	shift
	"$PHARO_VM" --codeSize="${CODE_SIZE:-8m}" --headless "$image" --no-default-preferences "$@"
}

# Compile the small kernel, and save BUILD/check.image: the Pharo image with
# llvm2pharo, the machine and its tests loaded.
build_image() {
	"$HERE/compile.sh" "$BUILD"
	cp "$PHARO_IMAGE" "$BUILD/check.image"
	cp "${PHARO_IMAGE%.image}.changes" "$BUILD/check.changes"
	for sources in "$(dirname "$PHARO_IMAGE")"/*.sources; do
		[ -e "$BUILD/$(basename "$sources")" ] || cp "$sources" "$BUILD/"
	done
	pharo "$BUILD/check.image" st "$LLVM2PHARO/scripts/load.st" "$HERE/load.st" "$HERE/save.st"
}
