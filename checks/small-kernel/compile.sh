#!/bin/sh
# Compile the small kernel and its scenarios to LLVM bitcode, twice:
#   BUILD/small-kernel.bc          the image keeps the flag that enables interrupts
#   BUILD/small-kernel-memflag.bc  the kernel keeps it in its own memory
#
#   checks/small-kernel/compile.sh BUILD
set -eu
[ $# -eq 1 ] || { echo "usage: $0 BUILD" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
BUILD=$1
CLANG=${CLANG:-clang}
LLVM_LINK=${LLVM_LINK:-llvm-link}
# The triple and the -f flags are those the kernel is compiled with for the translator.
FLAGS="--target=wasm32-unknown-unknown -O2 -nostdlib -Wall -Werror \
	-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks"

mkdir -p "$BUILD/objects"
build() {
	name=$1
	shift
	for source in small-kernel scenarios; do
		"$CLANG" $FLAGS "$@" -c -emit-llvm "$HERE/$source.c" -o "$BUILD/objects/$name.$source.bc"
	done
	"$LLVM_LINK" "$BUILD/objects/$name.small-kernel.bc" "$BUILD/objects/$name.scenarios.bc" -o "$BUILD/$name.bc"
}
build small-kernel
build small-kernel-memflag -DIRQ_FLAG_IN_MEMORY
