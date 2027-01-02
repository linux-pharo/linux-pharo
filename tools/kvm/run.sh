#!/bin/sh
# Start guests on the real CPU from programs inside the Linux that runs in
# a Pharo image, and compare with what the same programs print outside: a
# guest of a few instructions (kvm.c), and an x86_64 Linux (boot.c).
#
#   tools/kvm/run.sh
#
# Needs what "./build.sh fetch" and "./build.sh build" leave in
# WORK (default: work/ of this repository), a /dev/kvm that this user may
# open, the tools that build.sh needs, and libelf's headers for the guest's
# kernel. x86_64 only.
#
# Each is compiled twice: for this machine, and for the Linux in
# the image, as bitcode with the C library for it. Both see the
# structures of x86_64, from the headers that the kernel tree installs for
# ARCH=x86.
# Exit status: 0 when both printed the same and every line of
# expected-lines.txt is in the log, WORK/kvm/boot.log.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
. "$ROOT/versions.lock"
WORK=$(cd "${WORK:-$ROOT/work}" && pwd)
LINUX_SRC=${LINUX_SRC:-$WORK/linux}
MUSL_SRC=${MUSL_SRC:-$WORK/musl-pharo}
LLVM2PHARO=${LLVM2PHARO:-$WORK/llvm2pharo}
PHARO_VM=${PHARO_VM:-$WORK/vm/pharo}
OUT=$WORK/kvm
[ "$(uname -m)" = x86_64 ] || { echo "$0: the guests are programs for x86_64" >&2; exit 3; }
[ -d "/usr/lib/llvm-$CLANG_VERSION/bin" ] && PATH="/usr/lib/llvm-$CLANG_VERSION/bin:$PATH"
mkdir -p "$OUT"

echo "== building the guest"
make -s -C "$LINUX_SRC" ARCH=x86 O="$OUT/x86" INSTALL_HDR_PATH="$OUT/x86-headers" headers_install > "$OUT/headers.log" 2>&1 ||
	{ tail "$OUT/headers.log" >&2; exit 4; }
guest=
if "$HERE/guest.sh" "$LINUX_SRC" "$OUT" > "$OUT/guest-build.log" 2>&1; then
	guest="file /bzImage $OUT/guest.bzImage 0644 0 0"
else
	# The rest is still worth running; the lines of this guest will be missing.
	echo "the guest's kernel did not build:"
	grep -i -e 'error' -e '\*\*\*' "$OUT/guest-build.log" | head -20
fi

echo "== outside"
for program in kvm boot; do
	"${HOSTCC:-cc}" -O2 -Wall -Wextra -o "$OUT/$program.host" "$HERE/$program.c"
done
"$OUT/kvm.host" | tee "$OUT/host.log"
"$OUT/kvm.host" exits 2000
[ -z "$guest" ] || timeout 60 "$OUT/boot.host" "$OUT/guest.bzImage" 32 | tee "$OUT/host-guest.log"

echo "== building the C library and the programs"
[ -e "$WORK/libc/lib/libc.a" ] || "$ROOT/tools/user/musl.sh" "$MUSL_SRC" "$WORK/libc" > /dev/null
for program in init kvm boot; do
	clang --target=wasm32-unknown-unknown -Xclang -mlong-double-64 -fmath-errno -O2 \
		-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
		-Wall -Wextra -nostdinc -isystem "$WORK/libc/include" -isystem "$OUT/x86-headers/include" \
		-c -emit-llvm "$HERE/$program.c" -o "$OUT/$program.o"
	"$ROOT/tools/user/link.py" -o "$OUT/$program" --libc "$WORK/libc/lib" "$OUT/$program.o"
done
"${HOSTCC:-cc}" -O1 -o "$OUT/gen_init_cpio" "$LINUX_SRC/scripts/gen_init_cpio.c"
cat > "$OUT/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
file /init $OUT/init 0755 0 0
file /kvm $OUT/kvm 0755 0 0
file /boot $OUT/boot 0755 0 0
$guest
LIST
"$OUT/gen_init_cpio" "$OUT/initramfs.list" > "$OUT/initramfs.cpio"

echo "== inside"
export LLVM2PHARO PHARO_VM
export LLVM2PHARO_LIBLLVM="${LLVM2PHARO_LIBLLVM:-libLLVM.so.$CLANG_VERSION.1}"
INITRD="$OUT/initramfs.cpio" timeout "${BOOT_TIMEOUT:-300}" \
	"$ROOT/tools/boot/boot.sh" "$WORK/build" console=pharo < /dev/null 2>&1 | tee "$OUT/boot.log" || true

echo "== inside, on a machine that has none"
KVM=0 INITRD="$OUT/initramfs.cpio" timeout "${BOOT_TIMEOUT:-300}" \
	"$ROOT/tools/boot/boot.sh" "$WORK/build" console=pharo < /dev/null > "$OUT/boot-without.log" 2>&1 || true

failed=0
if grep -q -F "init: this machine has no /dev/kvm" "$OUT/boot-without.log" && ! grep "^kvm: virtual machines" "$OUT/boot-without.log"; then
	echo "without the host's device there is none inside"
else
	tail -n 20 "$OUT/boot-without.log"
	failed=1
fi
# The console ends its lines with CR LF. Everything the program printed
# outside has to be there, in the same order and nothing in between.
tr -d '\r' < "$OUT/boot.log" | sed -n '/^Hello from a guest/,/a child of fork/p' > "$OUT/guest.log"
if cmp "$OUT/host.log" "$OUT/guest.log"; then
	echo "the program printed the same inside and outside"
else
	diff "$OUT/host.log" "$OUT/guest.log" || true
	failed=1
fi
# The guest Linux: what its program printed.
: >> "$OUT/host-guest.log"
tr -d '\r' < "$OUT/host-guest.log" | grep -e '^guest: ' -e '^2 3 5 ' > "$OUT/host-guest.lines" || true
tr -d '\r' < "$OUT/boot.log" | grep -e '^guest: ' -e '^2 3 5 ' > "$OUT/guest-guest.lines" || true
if [ -s "$OUT/host-guest.lines" ] && cmp "$OUT/host-guest.lines" "$OUT/guest-guest.lines"; then
	echo "the guest Linux printed the same inside and outside"
else
	failed=1
fi
while IFS= read -r line; do
	case "$line" in '' | '#'*) continue ;; esac
	if grep -q -F -e "$line" "$OUT/boot.log"; then
		echo "found:   $line"
	else
		echo "MISSING: $line"
		failed=1
	fi
done < "$HERE/expected-lines.txt"
exit $failed
