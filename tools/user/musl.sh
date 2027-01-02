#!/bin/sh
# Build the C library, musl, for the Pharo machine: every object is LLVM
# bitcode, and nothing is linked.
#
#   tools/user/musl.sh MUSL PREFIX
#
# MUSL is a checkout of musl with the port (arch/pharo). PREFIX receives
# include/ and lib/ (crt1.o and libc.a), which is what build.sh and
# link.py take; the build itself is in PREFIX/build.
#
#   CLANG   the compiler (default: clang). It needs the wasm32 target.
#   LLVM_AR, LLVM_RANLIB  (default: llvm-ar, llvm-ranlib)
#   JOBS    parallel jobs (default: the number of CPUs)
set -eu
[ $# -eq 2 ] || { echo "usage: $0 MUSL PREFIX" >&2; exit 2; }
MUSL=$(realpath "$1")
mkdir -p "$2"
PREFIX=$(realpath "$2")
mkdir -p "$PREFIX/build" "$PREFIX/lib"
cd "$PREFIX/build"

# The target names the port; the compiler is told the triple it borrows, and to make
# long double a double: the translator computes with 32 and 64 bits, not with the 128
# that wasm32 gives a long double. Every program that uses this library needs the same.
[ -e config.mak ] || "$MUSL/configure" --target=pharo --disable-shared --prefix="$PREFIX" \
	CC="${CLANG:-clang} --target=wasm32-unknown-unknown -Xclang -mlong-double-64" CFLAGS="-O2 -emit-llvm" \
	AR="${LLVM_AR:-llvm-ar}" RANLIB="${LLVM_RANLIB:-llvm-ranlib}" > configure.log
# Not "all": the start files for position-independent programs need a
# dynamic linker's relocations, which this machine does not have.
if ! make -j"${JOBS:-$(nproc)}" lib/libc.a lib/crt1.o install-headers > make.log 2>&1; then
	echo "musl did not build; the end of $PREFIX/build/make.log:" >&2
	tail -n 20 make.log | cut -c1-300 >&2
	exit 1
fi
cp lib/libc.a lib/crt1.o "$PREFIX/lib/"
ls -l "$PREFIX/lib/libc.a" "$PREFIX/lib/crt1.o"
