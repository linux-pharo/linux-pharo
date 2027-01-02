#!/bin/sh
# GCC, the compiler that builds a current Linux kernel, as a program for the
# Linux that runs in a Pharo image.
#
#   tools/gcc/build.sh [fetch|outside|inside|tools|count|all]
#                                                           (default: all)
#
#   fetch    get what versions.lock in this directory names, check it, unpack
#   outside  build the assembler, the linker and the compiler for this
#            computer, all for x86_64 as the target: what the results from
#            inside are compared with
#   inside   build cc1, the compiler proper, as it was released, to LLVM
#            bitcode for the Pharo machine, with the same options
#   tools    the same for as, ld and ar of binutils
#   count    translate that cc1 without running it: how large its functions
#            are, how many values they keep outside the method's own
#            temporaries, what of it cannot be translated
#
#   WORK         the directory to work in (default: ./work). It holds musl-pharo
#                and llvm2pharo, which ./build.sh fetch puts there.
#   CXX_HEADERS  the headers of libc++ (default: those of the package
#                libc++-NN-dev, NN being CLANG_VERSION of versions.lock)
#   INSIDE_FLAGS how clang optimizes cc1 (default: -O2)
#   JOBS         parallel jobs (default: the number of CPUs)
#
# Needs clang, llvm-link, opt, llvm-ar (of CLANG_VERSION), the headers of
# libc++, g++, make, m4, flex, bison, xz, python3.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/../.." && pwd)
. "$TOP/versions.lock"
. "$HERE/versions.lock"
mkdir -p "${WORK:-$TOP/work}"
WORK=$(realpath "${WORK:-$TOP/work}")
OUT=$WORK/gcc
SOURCE=$OUT/source
JOBS=${JOBS:-$(nproc)}
TARGET=x86_64-unknown-linux-gnu
[ ! -d "/usr/lib/llvm-$CLANG_VERSION/bin" ] || PATH="/usr/lib/llvm-$CLANG_VERSION/bin:$PATH"
PATH=$OUT/outside/bin:$PATH
export PATH
mkdir -p "$OUT/logs"

stop() { echo "tools/gcc/build.sh: $*" >&2; exit 3; }

# Run a command with its output in a log, and show the end of it when it fails.
logged() { # NAME COMMAND...
	log=$OUT/logs/$1.log
	shift
	"$@" > "$log" 2>&1 || { tail -n 40 "$log" | cut -c1-400 >&2; stop "failed: $* (the log is $log)"; }
}

get() { # URL SHA256 DIRECTORY
	file=$OUT/fetched/${1##*/}
	mkdir -p "$OUT/fetched" "$SOURCE"
	if ! echo "$2  $file" | sha256sum --check --status 2>/dev/null; then
		echo "fetching $1"
		curl --fail --silent --show-error --location --retry 3 -o "$file" "$1" || stop "could not fetch $1"
		echo "$2  $file" | sha256sum --check --quiet || stop "$file does not match its checksum"
	fi
	rm -rf "${SOURCE:?}/$3"
	mkdir "$SOURCE/$3"
	tar -xf "$file" -C "$SOURCE/$3" --strip-components=1
}

fetch() {
	get "$GCC_URL" "$GCC_SHA256" gcc
	get "$GMP_URL" "$GMP_SHA256" gmp
	get "$MPFR_URL" "$MPFR_SHA256" mpfr
	get "$MPC_URL" "$MPC_SHA256" mpc
	get "$BINUTILS_URL" "$BINUTILS_SHA256" binutils
}

configure() { # NAME SOURCE OPTION...: in the directory $BUILD/NAME
	name=$1 source=$2
	shift 2
	rm -rf "${BUILD:?}/$name"
	mkdir -p "$BUILD/$name"
	(cd "$BUILD/$name" && logged "$SIDE-$name-configure" "$SOURCE/$source/configure" "$@")
}

# The three libraries of numbers that GCC needs.
numbers() { # OPTION...
	configure gmp gmp "$@" --disable-shared --disable-assembly --prefix="$PREFIX"
	logged "$SIDE-gmp" make -C "$BUILD/gmp" -j"$JOBS" install
	configure mpfr mpfr "$@" --disable-shared --prefix="$PREFIX" --with-gmp="$PREFIX"
	logged "$SIDE-mpfr" make -C "$BUILD/mpfr/src" -j"$JOBS" install
	configure mpc mpc "$@" --disable-shared --prefix="$PREFIX" --with-gmp="$PREFIX" --with-mpfr="$PREFIX"
	logged "$SIDE-mpc" make -C "$BUILD/mpc" -j"$JOBS" install MAKEINFO=true
}

# The same on both sides: what is compiled in, and how the compiler behaves.
compiler() { # OPTION...
	configure gcc gcc "$@" --target="$TARGET" --prefix="$PREFIX" \
		--with-gmp="$PREFIX" --with-mpfr="$PREFIX" --with-mpc="$PREFIX" --without-isl \
		--enable-languages=c --enable-checking=release --without-headers --with-newlib \
		--disable-bootstrap --disable-nls --disable-shared --disable-threads --disable-multilib \
		--disable-lto --disable-plugin --disable-decimal-float --disable-libssp --disable-libgomp \
		--disable-libquadmath --disable-libatomic --disable-libmpx --disable-libvtv --disable-werror
}

outside() {
	SIDE=outside BUILD=$OUT/outside/build PREFIX=$OUT/outside
	mkdir -p "$BUILD"
	configure binutils binutils --target="$TARGET" --prefix="$PREFIX" --disable-nls --disable-werror \
		--disable-gdb --disable-gprof --disable-gprofng --disable-shared --disable-plugins --without-zstd
	logged outside-binutils make -C "$BUILD/binutils" -j"$JOBS" all-gas all-ld all-binutils MAKEINFO=true
	logged outside-binutils-install make -C "$BUILD/binutils" install-gas install-ld install-binutils MAKEINFO=true
	cc -O2 -c "$HERE/qsort.c" -o "$OUT/outside/qsort.o"
	numbers
	compiler LDFLAGS="$OUT/outside/qsort.o" CFLAGS="-O2 -w" CXXFLAGS="-O2 -w"
	logged outside-gcc make -C "$BUILD/gcc" -j"$JOBS" all-gcc MAKEINFO=true
	logged outside-gcc-install make -C "$BUILD/gcc" install-gcc MAKEINFO=true
	"$TARGET-gcc" --version | head -n 1
}

# The compiler for the Pharo machine, and how a configure script is told of it.
compiler_for_the_machine() {
	[ -x "$OUT/outside/bin/$TARGET-as" ] || stop "no assembler in $OUT/outside: run '$0 outside' first"
	SIDE=inside BUILD=$OUT/inside/build PREFIX=$OUT/inside
	mkdir -p "$BUILD"
	LIBC=$WORK/libc
	CXX_HEADERS=${CXX_HEADERS:-/usr/lib/llvm-$CLANG_VERSION/include/c++/v1}
	CLANG=clang
	export LIBC CXX_HEADERS CLANG
	[ -e "$CXX_HEADERS/algorithm" ] || stop "no headers of libc++ in $CXX_HEADERS"
	if [ ! -e "$OUT/inside/qsort.o" ]; then
		"$TOP/tools/user/musl.sh" "$WORK/musl-pharo" "$LIBC" > /dev/null
		"$HERE/cc" -O2 -c "$HERE/c++/runtime.c" -o "$OUT/inside/runtime.o"
		"$HERE/cc" as-c++ -O2 -c "$HERE/c++/string.cc" -o "$OUT/inside/string.o"
		"$HERE/cc" -O2 -c "$HERE/qsort.c" -o "$OUT/inside/qsort.o"
	fi
	RUNTIME="$OUT/inside/runtime.o $OUT/inside/string.o $OUT/inside/qsort.o"
	export RUNTIME
}

inside() {
	compiler_for_the_machine
	flags=${INSIDE_FLAGS:--O2}
	set -- CC="$HERE/cc" CXX="$HERE/cc as-c++" AR=llvm-ar RANLIB=llvm-ranlib NM=llvm-nm \
		CC_FOR_BUILD=cc CXX_FOR_BUILD=c++ CFLAGS="$flags -w" CXXFLAGS="$flags -w"
	numbers --host=none "$@"
	compiler --host=wasm32-unknown-none "$@" \
		CFLAGS_FOR_BUILD="-O1 -w" CXXFLAGS_FOR_BUILD="-O1 -w"
	logged inside-gcc-libraries make -C "$BUILD/gcc" -j"$JOBS" all-build-libiberty all-build-libcpp all-libiberty all-libbacktrace \
		all-libcpp all-libdecnumber all-zlib configure-gcc MAKEINFO=true
	# What GCC found out about the assembler and the linker decides what it writes.
	for side in outside inside; do
		grep -E '^#define (HAVE_(AS|LD|GAS|GNU)_|DEFAULT_|ENABLE_|USE_)' "$OUT/$side/build/gcc/gcc/auto-host.h" |
			sort > "$OUT/$side/found"
	done
	diff "$OUT/outside/found" "$OUT/inside/found" > "$OUT/logs/found.diff" || echo "the two sides are configured differently: $OUT/logs/found.diff"
	# GCC's own configure takes -O2 out of the options; its top directory hands them
	# on again, and so does this.
	logged inside-cc1 make -C "$BUILD/gcc/gcc" -j"$JOBS" cc1 MAKEINFO=true USE_THIN_ARCHIVES=no \
		CC_FOR_BUILD=cc CXX_FOR_BUILD=c++ CFLAGS="$flags -w" CXXFLAGS="$flags -w"
	cp "$BUILD/gcc/gcc/cc1" "$OUT/cc1"
	ls -l "$OUT/cc1"
}

tools() {
	compiler_for_the_machine
	flags=${INSIDE_FLAGS:--O2}
	configure binutils binutils --host=wasm32-unknown-none CC="$HERE/cc" CXX="$HERE/cc as-c++" AR=llvm-ar \
		RANLIB=llvm-ranlib NM=llvm-nm CC_FOR_BUILD=cc CXX_FOR_BUILD=c++ CFLAGS="$flags -w" CXXFLAGS="$flags -w" \
		--target="$TARGET" --prefix=/usr --disable-nls --disable-werror --disable-gdb --disable-gprof \
		--disable-gprofng --disable-shared --disable-plugins --disable-libctf --without-zstd
	logged inside-binutils make -C "$BUILD/binutils" -j"$JOBS" all-gas all-ld all-binutils MAKEINFO=true
	cp "$BUILD/binutils/gas/as-new" "$OUT/as"
	cp "$BUILD/binutils/ld/ld-new" "$OUT/ld"
	cp "$BUILD/binutils/binutils/ar" "$OUT/ar"
	ls -l "$OUT/as" "$OUT/ld" "$OUT/ar"
}

count() {
	[ -e "$OUT/cc1" ] || stop "no cc1 in $OUT: run '$0 inside' first"
	LLVM2PHARO=${LLVM2PHARO:-$WORK/llvm2pharo}
	PHARO_VM=${PHARO_VM:-$WORK/vm/pharo}
	: "${LLVM2PHARO_LIBLLVM:=libLLVM.so.$CLANG_VERSION.1}"
	export PHARO_VM LLVM2PHARO_LIBLLVM
	LINUX_PHARO_PROGRAM=$OUT/cc1 LINUX_PHARO_TABLE=$OUT/functions.tsv LLVM2PHARO_ROOT=$LLVM2PHARO \
		"$PHARO_VM" --headless "${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
		"$LLVM2PHARO/scripts/load.st" "$HERE/count.st" > "$OUT/count.txt" || { tail "$OUT/count.txt"; exit 1; }
	cat "$OUT/count.txt"
}

case "${1:-all}" in
	fetch | outside | inside | tools | count) $1 ;;
	all) fetch; outside; inside; tools; count ;;
	*) sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p}' "$0" >&2; exit 2 ;;
esac
