#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Check the translator against real kernel code.
#
#   KERNEL_SRC=/path/to/linux LLVM2PHARO=/path/to/llvm2pharo ./run.sh
#
# 1. Compile the files listed in files.txt, and drivers.c, to LLVM bitcode for the
#    wasm32 triple (compile.sh; the kernel tree is only read).
# 2. Link them into one module, all.bc.
# 3. Build the same module as WebAssembly and let node call every function listed in
#    drivers.cases with generated arguments: the reference answers.
# 4. Let llvm2pharo translate all.bc to Pharo methods, make the same calls, and compare.
# 5. Take memcpy, memmove and memset out of the module, as arch/pharo and the C library
#    leave them out, and compare again: now the machine answers them (src/LinuxPharo-Machine).
#
# Exits with 0 only when every call answered what the reference answered.
# Needs clang with the wasm32 target, llvm-link, llvm-extract, wasm-ld, node, bc, a
# host C compiler, and what llvm2pharo needs (PHARO_VM, and its image).
set -eu
: "${KERNEL_SRC:?set KERNEL_SRC to a Linux source tree}"
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
HERE=$(cd "$(dirname "$0")" && pwd)
export BUILD=${BUILD:-$HERE/build}
CLANG=${CLANG:-clang}
CASES_PER_FUNCTION=${CASES_PER_FUNCTION:-1000}
FLAGS="--target=wasm32-unknown-unknown -O2 -nostdlib -std=gnu11 -funsigned-char -fno-builtin
	-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks"

files=$(sed 's/#.*//' "$HERE/files.txt")
"$HERE/compile.sh" $files

"$CLANG" $FLAGS -c -emit-llvm "$HERE/drivers.c" -o "$BUILD/bc/drivers.bc"
objects="$BUILD/bc/drivers.bc"
for file in $files; do objects="$objects $BUILD/bc/$(basename "$file" .c).bc"; done
llvm-link $objects -o "$BUILD/linked.bc"

deletions=""
for name in $(sed 's/#.*//' "$HERE/not-yet.txt"); do deletions="$deletions --func=$name"; done
if [ -n "$deletions" ]; then
	llvm-extract --delete $deletions "$BUILD/linked.bc" -o "$BUILD/all.bc"
else
	cp "$BUILD/linked.bc" "$BUILD/all.bc"
fi

exports=""
for name in $(sed 's/#.*//' "$HERE/drivers.cases" | awk 'NF { print $1 }'); do
	exports="$exports -Wl,--export=$name"
done
"$CLANG" $FLAGS -Wl,--no-entry -Wl,--allow-undefined $exports \
	"$BUILD/all.bc" "$HERE/reference-support.c" -o "$BUILD/all.wasm"
node "$LLVM2PHARO/tests/reference/make-expected.mjs" "$BUILD/all.wasm" "$HERE/drivers.cases" \
	"$CASES_PER_FUNCTION" > "$BUILD/all.expected"

"$LLVM2PHARO/scripts/compare.sh" "$BUILD/all.bc" "$BUILD/all.expected"

echo "== the same, with memcpy, memmove and memset answered by the machine"
llvm-extract --delete --func=memcpy --func=memmove --func=memset "$BUILD/all.bc" -o "$BUILD/machine.bc"
export LLVM2PHARO_ROOT="$(cd "$LLVM2PHARO" && pwd)"
export LINUX_PHARO_SRC="$HERE/../../src"
export LLVM2PHARO_BITCODE="$BUILD/machine.bc" LLVM2PHARO_EXPECTED="$BUILD/all.expected"
"${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --headless "${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" \
	--no-default-preferences st "$LLVM2PHARO/scripts/load.st" "$HERE/load-machine.st" "$LLVM2PHARO/scripts/compare.st"
