#!/bin/sh
# TCP between two machines of one image: bytes a second and the time of one
# byte there and back, for several sizes of frames, next to the loopback
# device of one machine.
#
#   ./build.sh fetch
#   experiments/network/between.sh
#
# Takes the variables of tools/network/pair.sh, and
#   MTUS     the sizes, separated by spaces (default: 1500 9000 65520)
#   ROUNDS   how often each is measured (default: 1)
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
WORK=$(realpath "${WORK:-work}")
export WORK
# Builds the C library when it is not there.
out=$WORK/pair
mkdir -p "$out"
[ -e "$out/libc/lib/libc.a" ] || "$ROOT/tools/user/musl.sh" "${MUSL_SRC:-$WORK/musl-pharo}" "$out/libc" > "$out/libc.log" 2>&1
. "$ROOT/versions.lock"
[ ! -d "/usr/lib/llvm-$CLANG_VERSION/bin" ] || PATH=/usr/lib/llvm-$CLANG_VERSION/bin:$PATH
clang --target=wasm32-unknown-unknown -O2 -fno-strict-overflow -fno-strict-aliasing \
	-fno-delete-null-pointer-checks -Wall -c -emit-llvm -nostdinc -isystem "$out/libc/include" \
	"$HERE/between.c" -o "$out/between.o"
"$ROOT/tools/user/link.py" -o "$out/between" --libc "$out/libc/lib" "$out/between.o"
for round in $(seq "${ROUNDS:-1}"); do
	for mtu in ${MTUS:-1500 9000 65520}; do
		echo "MTU $mtu, round $round"
		MTU=$mtu PROGRAMS="between=$out/between" "$ROOT/tools/network/pair.sh" "$HERE/between.st"
	done
done
