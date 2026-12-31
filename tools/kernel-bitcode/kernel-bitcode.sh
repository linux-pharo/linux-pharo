#!/bin/sh
# Compile a whole kernel to LLVM bitcode for the wasm32 triple, one bitcode file per
# object, so that llvm2pharo can count what the kernel needs (scripts/census.sh).
# Nothing is linked and nothing runs.
#
#   tools/kernel-bitcode/kernel-bitcode.sh WORKDIR          # say what would be done
#   tools/kernel-bitcode/kernel-bitcode.sh --run WORKDIR    # do it
#
# The kernel is the Linux/Wasm tree: mainline has no architecture that compiles for a
# wasm32 triple, and arch/pharo does not exist yet. Its build goes through wrappers
# that turn the kernel's compiler options into ones clang accepts for WebAssembly;
# those come from the linux-wasm repository. Both are fetched at fixed commits.
#
# What comes out, under WORKDIR/out:
#   bitcode/           the object files that are bitcode, in the tree's layout
#   bitcode-files.txt  their paths
#   not-bitcode.txt    objects that are not bitcode (assembler sources)
#   build.log          the build's output (the build goes on past files that fail)
#   failed.txt         the sources that did not compile
#   kernel-bitcode.tar.zst   bitcode/ and the lists, to carry away
#
# Settings (environment):
#   JOBS            parallel compilations             (default: the number of CPUs)
#   LLVM_BIN        directory of clang and llvm-*     (default: /usr/lib/llvm-21/bin)
#   KERNEL_CONFIG   the configuration to build        (default: wasm32_nommu_defconfig)
set -eu

KERNEL_REPO=https://github.com/joelseverin/linux.git
KERNEL_BRANCH=wasm-7.0
KERNEL_COMMIT=039e5f3e583f56f329657d1fe9945510dba10f41
WRAPPER_REPO=https://github.com/joelseverin/linux-wasm.git
WRAPPER_COMMIT=3103d5c877a8f6251b4b451c866a46941fd1fab3

run=no
if [ "${1:-}" = "--run" ]; then run=yes; shift; fi
[ $# -eq 1 ] || { echo "usage: $0 [--run] WORKDIR" >&2; exit 2; }
WORK=$1
JOBS=${JOBS:-$(nproc)}
LLVM_BIN=${LLVM_BIN:-/usr/lib/llvm-21/bin}
KERNEL_CONFIG=${KERNEL_CONFIG:-wasm32_nommu_defconfig}

if [ "$run" = no ]; then
	cat <<PLAN
Would, in $WORK:
  1. fetch $KERNEL_REPO at $KERNEL_COMMIT ($KERNEL_BRANCH), one commit deep
  2. fetch $WRAPPER_REPO at $WRAPPER_COMMIT, for tools/fake-llvm
  3. configure:  make ARCH=wasm $KERNEL_CONFIG
  4. compile:    make -k -j$JOBS KCFLAGS="-D__DISABLE_EXPORTS" ., with -emit-llvm
  5. collect the objects that are bitcode into $WORK/out

Estimates, not measurements (see README.md next to this script):
  download    about 300 MB
  disk        about 3 GB (source 1.6 GB, objects and bitcode under 1 GB)
  memory      2 GB is enough for the compilations
  time        about 1 CPU-hour: 30 to 60 minutes with 2 CPUs, under 10 with 16

Run it with:  $0 --run $WORK
PLAN
	exit 0
fi

mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
OUT="$WORK/out"
BUILD="$WORK/build"
mkdir -p "$OUT/bitcode" "$BUILD"

fetch() {	# fetch REPO COMMIT DIRECTORY: one commit, no history
	[ -d "$3/.git" ] && return 0
	git init -q "$3"
	git -C "$3" remote add origin "$1"
	git -C "$3" fetch -q --depth 1 origin "$2"
	git -C "$3" checkout -q FETCH_HEAD
}
fetch "$KERNEL_REPO" "$KERNEL_COMMIT" "$WORK/linux"
fetch "$WRAPPER_REPO" "$WRAPPER_COMMIT" "$WORK/linux-wasm"

# -emit-llvm goes in through a wrapper and not through KCFLAGS, because not every
# compilation may produce bitcode: the kernel reads constants back out of assembler
# text (bounds.s, asm-offsets.s, devicetable-offsets.s, made with -S), and
# scripts/mod/mk_elfconfig looks at the object of scripts/mod/empty.c.
TOOLS="$WORK/llvm"
rm -rf "$TOOLS"
mkdir -p "$TOOLS"
ln -s "$LLVM_BIN"/* "$TOOLS"/
rm -f "$TOOLS/clang"
cat > "$TOOLS/clang" <<WRAPPER
#!/bin/sh
emit=
for arg; do [ "\$arg" = -c ] && emit=-emit-llvm; done
for arg; do case "\$arg" in -S | -E | *.S | */scripts/mod/empty.c) emit= ;; esac; done
exec "$LLVM_BIN/clang" "\$@" \$emit
WRAPPER
chmod +x "$TOOLS/clang"

# LLVM= must end with a slash, or the kernel's Makefile reads it as LLVM=1.
kernel_make() {
	make -C "$WORK/linux" O="$BUILD" ARCH=wasm \
		LLVM="$WORK/linux-wasm/tools/fake-llvm/" REAL_LLVM="$TOOLS/" \
		CROSS_COMPILE=wasm32-unknown-unknown- HOSTCC="${HOSTCC:-gcc}" "$@"
}

kernel_make "$KERNEL_CONFIG" > "$OUT/build.log" 2>&1
# The goal "." is the kernel's own name for "descend into every directory": it makes
# every built-in.a and stops before anything is linked. (vmlinux.a cannot be asked
# for by name: the Makefile takes *.a for a single file in a subdirectory.)
# -k: go on past files that do not compile; they are listed below.
kernel_make -k -j"$JOBS" KCFLAGS="-D__DISABLE_EXPORTS" . >> "$OUT/build.log" 2>&1 || true

rm -rf "$OUT/bitcode"
: > "$OUT/bitcode-files.txt"
: > "$OUT/not-bitcode.txt"
(cd "$BUILD" && find . -name '*.o' -type f | sort) | while read -r object; do
	# LLVM bitcode starts with the bytes 42 43 C0 DE.
	if [ "$(od -A n -t x1 -N 4 "$BUILD/$object" | tr -d ' ')" = 4243c0de ]; then
		mkdir -p "$OUT/bitcode/$(dirname "$object")"
		cp "$BUILD/$object" "$OUT/bitcode/$object"
		echo "bitcode/$object" >> "$OUT/bitcode-files.txt"
	else
		echo "$object" >> "$OUT/not-bitcode.txt"
	fi
done
grep -E '^make.*\*\*\*|error:' "$OUT/build.log" | sort -u > "$OUT/failed.txt" || true
tar -C "$OUT" --zstd -cf "$OUT/kernel-bitcode.tar.zst" bitcode bitcode-files.txt not-bitcode.txt failed.txt

echo "bitcode files: $(wc -l < "$OUT/bitcode-files.txt")"
echo "objects that are not bitcode: $(wc -l < "$OUT/not-bitcode.txt")"
echo "lines in failed.txt: $(wc -l < "$OUT/failed.txt")"
echo "bitcode size: $(du -sh "$OUT/bitcode" | cut -f1)"
echo "next: cd $OUT && /path/to/llvm2pharo/scripts/census.sh \$(cat bitcode-files.txt) > census.txt"
