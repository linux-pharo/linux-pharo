#!/bin/sh
# Build mruby for the Pharo machine: its objects are LLVM bitcode, and
# link.py joins them with the C library into two executables.
#
#   tools/user/mruby.sh MRUBY MUSL OUT
#
# MRUBY is the source of mruby, unchanged. MUSL is a C library built by
# musl.sh (its PREFIX). OUT receives the build (OUT/build), the programs for
# the machine (OUT/mruby, OUT/mirb) and, in OUT/build/host/bin, the same
# mruby for the machine that builds. What is built is in mruby_config.rb.
#
#   CLANG     the compiler (default: clang). It needs the wasm32 target.
#   LLVM_AR   (default: llvm-ar)
#   FLOAT=0   build without floating point (default: with it, and with Math)
set -eu
[ $# -eq 3 ] || { echo "usage: $0 MRUBY MUSL OUT" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
MRUBY=$(realpath "$1")
MUSL=$(realpath "$2")
mkdir -p "$3/build"
OUT=$(realpath "$3")

# The linker of the cross build: link.py takes bitcode files, so the
# archives mruby makes are given to it as their members.
cat > "$OUT/ld" <<LD
#!/bin/sh
set -eu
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
exec "$HERE/link.py" -o "\$out" --libc "$MUSL/lib" \$files
LD
chmod +x "$OUT/ld"

PHARO_CC="${CLANG:-clang}" PHARO_AR="${LLVM_AR:-llvm-ar}" PHARO_LD="$OUT/ld" \
	PHARO_MUSL="$MUSL" PHARO_FLOAT="${FLOAT:-1}" \
	MRUBY_CONFIG="$HERE/mruby_config.rb" MRUBY_BUILD_DIR="$OUT/build" \
	rake -f "$MRUBY/Rakefile" -C "$MRUBY" > "$OUT/make.log" 2>&1 || {
	echo "mruby did not build; the end of $OUT/make.log:" >&2
	tail -n 20 "$OUT/make.log" | cut -c1-300 >&2
	exit 1
}
for program in mruby mirb; do
	cp "$OUT/build/pharo/bin/$program" "$OUT/$program"
	ls -l "$OUT/$program"
done
