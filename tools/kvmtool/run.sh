#!/bin/sh
# Start the guest of guest.sh from the Linux in the image: kvmtool runs there
# as a program and opens its /dev/kvm.
#
#   tools/kvmtool/run.sh KVMTOOL GUEST
#
# KVMTOOL is a checkout of kvmtool at the commit of versions.lock, GUEST the
# directory with vmlinuz, initramfs and disk.squashfs. Needs what
#   KERNEL_FEATURES=events+net+proc+multiuser+gateway ./build.sh fetch and build
# leave in WORK (default: work/ of this repository), a /dev/kvm that this
# user may open, and the tools that build.sh needs. x86_64 only.
#
#   LINUX_PHARO_MEMORY  of the Linux in the image (default: 512 MiB). It holds
#                       the guest's files twice while it unpacks them. The
#                       guest's own memory is not part of it.
#   NETWORK             when set to 1, the Linux in the image gets a gateway
#                       out of it (gateway.st), and the guest kvmtool's
#                       network, and pulls an image (default: none)
#   BOOT_TIMEOUT        seconds (default: 300)
#
# The console is this script's output and WORK/kvmtool/boot.log. Exit
# status: 0 when the container printed its greeting, with NETWORK=1 also when
# an image was pulled and ran.
set -eu
[ $# -eq 2 ] || { echo "usage: $0 KVMTOOL GUEST" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
. "$ROOT/versions.lock"
KVMTOOL=$(realpath "$1")
GUEST=$(realpath "$2")
WORK=$(cd "${WORK:-$ROOT/work}" && pwd)
LINUX_SRC=${LINUX_SRC:-$WORK/linux}
MUSL_SRC=${MUSL_SRC:-$WORK/musl-pharo}
LLVM2PHARO=${LLVM2PHARO:-$WORK/llvm2pharo}
PHARO_VM=${PHARO_VM:-$WORK/vm/pharo}
BUILD=${BUILD:-$WORK/build-events+net+proc+multiuser+gateway}
OUT=$WORK/kvmtool
[ -d "/usr/lib/llvm-$CLANG_VERSION/bin" ] && PATH="/usr/lib/llvm-$CLANG_VERSION/bin:$PATH"
mkdir -p "$OUT"

echo "== building kvmtool"
[ -d "$OUT/x86-headers" ] ||
	make -s -C "$LINUX_SRC" ARCH=x86 O="$OUT/x86" INSTALL_HDR_PATH="$OUT/x86-headers" headers_install > "$OUT/headers.log" 2>&1 ||
	{ tail "$OUT/headers.log" >&2; exit 4; }
[ -e "$WORK/libc/lib/libc.a" ] || "$ROOT/tools/user/musl.sh" "$MUSL_SRC" "$WORK/libc" > /dev/null
"$HERE/build.sh" "$KVMTOOL" "$WORK/libc" "$OUT/x86-headers" "$OUT"
for program in "$HERE/init" "$ROOT/tools/kvm/kvm"; do
	name=$(basename "$program")
	clang --target=wasm32-unknown-unknown -Xclang -mlong-double-64 -O2 \
		-fno-strict-overflow -fno-strict-aliasing -fno-delete-null-pointer-checks \
		-Wall -Wextra -nostdinc -isystem "$WORK/libc/include" -isystem "$OUT/x86-headers/include" \
		-c -emit-llvm "$program.c" -o "$OUT/$name.o"
	"$ROOT/tools/user/link.py" -o "$OUT/$name" --libc "$WORK/libc/lib" "$OUT/$name.o"
done
"${HOSTCC:-cc}" -O2 -Wall -Wextra -o "$OUT/kvm.host" "$ROOT/tools/kvm/kvm.c"

"${HOSTCC:-cc}" -O1 -o "$OUT/gen_init_cpio" "$LINUX_SRC/scripts/gen_init_cpio.c"
cp "$HERE/guest-command.txt" "$OUT/guest-command.txt"
echo "nameserver 10.0.2.3" > "$OUT/resolv.conf"
line=console=pharo
if [ "${NETWORK:-}" = 1 ]; then
	sed -i 's/^mode=none$/mode=user/' "$OUT/guest-command.txt"
	line="$line ip=10.0.2.15::10.0.2.2:255.255.255.0:machine:eth0:off"
	export SETUP="$HERE/gateway.st" MININET_PHARO_PACKAGES="${MININET_SRC:-$WORK/mininet-pharo}/src"
fi
cat > "$OUT/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/null 0666 0 0 c 1 3
nod /dev/kvm 0666 0 0 c 10 232
file /init $OUT/init 0755 0 0
file /lkvm $OUT/lkvm 0755 0 0
file /kvm $OUT/kvm 0755 0 0
dir /guest 0755 0 0
dir /etc 0755 0 0
file /etc/resolv.conf $OUT/resolv.conf 0644 0 0
file /guest/guest-command.txt $OUT/guest-command.txt 0644 0 0
file /guest/vmlinuz $GUEST/vmlinuz 0644 0 0
file /guest/initramfs $GUEST/initramfs 0644 0 0
file /guest/disk.squashfs $GUEST/disk.squashfs 0644 0 0
LIST
"$OUT/gen_init_cpio" "$OUT/initramfs.list" > "$OUT/initramfs.cpio"
ls -l "$OUT/initramfs.cpio"

echo "== inside"
export LLVM2PHARO PHARO_VM
export LLVM2PHARO_LIBLLVM="${LLVM2PHARO_LIBLLVM:-libLLVM.so.$CLANG_VERSION.1}"
export LINUX_PHARO_MEMORY="${LINUX_PHARO_MEMORY:-536870912}"
KVM=1 INITRD="$OUT/initramfs.cpio" timeout "${BOOT_TIMEOUT:-300}" \
	"$ROOT/tools/boot/boot.sh" "$BUILD" "$line" < /dev/null 2>&1 | tee "$OUT/boot.log" || true

# What "kvm events" printed has to be what it prints outside.
failed=0
"$OUT/kvm.host" events > "$OUT/events-outside.log"
tr -d '\r' < "$OUT/boot.log" | grep '^kvm: [^v]' > "$OUT/events-inside.log" || true
diff "$OUT/events-outside.log" "$OUT/events-inside.log" || failed=1
grep -F 'Hello from Docker!' "$OUT/boot.log" || failed=1
grep -F 'inside: kvmtool ended with status 0' "$OUT/boot.log" || failed=1
if [ "${NETWORK:-}" = 1 ]; then
	grep -F 'guest: pulled: status 0' "$OUT/boot.log" || failed=1
fi
exit $failed
