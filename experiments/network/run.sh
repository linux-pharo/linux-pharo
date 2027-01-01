#!/bin/sh
# How fast are sockets inside this machine? Build a kernel with the `net`
# features, boot it several times with speed.c as the program that runs after
# the small init, and once more with a sampler that says where the time goes.
#
#   LLVM2PHARO=/path/to/llvm2pharo MUSL=/path/to/musl-pharo \
#       experiments/network/run.sh KERNEL WORK
#
# KERNEL and MUSL are checkouts of the kernel and C library forks at the
# commits of versions.lock; WORK receives everything: SIZE/speed-N.log for
# each boot, SIZE/sampled.log, and host.log, the same program compiled for the machine
# this runs on (whose kernel may be anything; its name is in the log).
#
#   PHARO_VM    the Pharo VM launcher (default: llvm2pharo's own)
#   FEATURES    fragments of experiments/kernel-features (default: net)
#   BOOTS       boots that measure (default: 3)
#   SPEED_MS    milliseconds each test measures (default: 2000)
#   SAMPLED     the tests the sampler looks at, by a part of their name,
#               separated by spaces; empty for none
#               (default: tcp-two-65536 tcp-two-1024 tcp-two-trip)
#   CODE_SIZES  rooms for the JIT's machine code, separated by spaces, as
#               the VM's --codeSize takes them; the boots take turns and
#               their logs are in WORK/SIZE (default: 16m, what boot.sh takes)
#   SPEED_ONLY  only the tests whose names contain this
#   LINUX_PHARO_MEMORY  linear memory in bytes (default here: 128 MiB)
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}" "${MUSL:?set MUSL to a checkout of musl-pharo}"
[ $# -eq 2 ] || { sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p}' "$0" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
KERNEL=$(realpath "$1")
mkdir -p "$2"
WORK=$(realpath "$2")
export LLVM="${LLVM:-1}" LLVM2PHARO
export LINUX_PHARO_MEMORY="${LINUX_PHARO_MEMORY:-134217728}"
PHARO_VM=${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}
export PHARO_VM

fragments=
for name in $(echo "${FEATURES:-net}" | tr '+' ' '); do
	fragments="$fragments $ROOT/experiments/kernel-features/fragments/$name.config"
done
FRAGMENTS=$fragments "$ROOT/tools/boot/build.sh" "$KERNEL" "$WORK/build" > "$WORK/build.log" 2>&1

"$ROOT/tools/user/musl.sh" "$MUSL" "$WORK/libc" > /dev/null
MUSL=$WORK/libc LINUX=$KERNEL "$ROOT/tools/user/build.sh" "$WORK/user" > /dev/null
clang --target=wasm32-unknown-unknown -O2 -fno-strict-overflow -fno-strict-aliasing \
	-fno-delete-null-pointer-checks -Wall -c -emit-llvm -nostdinc -isystem "$WORK/libc/include" \
	"$HERE/speed.c" -o "$WORK/speed.o"
"$ROOT/tools/user/link.py" -o "$WORK/speed" --libc "$WORK/libc/lib" "$WORK/speed.o"
cat > "$WORK/speed.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
file /init $WORK/user/init 0755 0 0
file /tests $WORK/speed 0755 0 0
LIST
"$WORK/user/gen_init_cpio" "$WORK/speed.list" > "$WORK/speed.cpio"
export INITRD="$WORK/speed.cpio"

# Each line of the console with the seconds since the start in front, by the
# clock of the host.
stamp() {
	python3 -u -c '
import sys, time
start = time.time()
for line in iter(sys.stdin.buffer.readline, b""):
    sys.stdout.buffer.write(b"%8.3f " % (time.time() - start) + line)
    sys.stdout.buffer.flush()'
}

# The program ends, and with it /init: the kernel panics, which is how the
# boot is meant to end here.
sizes=${CODE_SIZES:-16m}
for size in $sizes; do
	mkdir -p "$WORK/$size"
	: > "$WORK/$size/sampled.log"
done
command_line="console=pharo speed_ms=${SPEED_MS:-2000}${SPEED_ONLY:+ speed_only=$SPEED_ONLY}"
for n in $(seq "${BOOTS:-3}"); do
	for size in $sizes; do
		CODE_SIZE=$size "$ROOT/tools/boot/boot.sh" "$WORK/build" "$command_line" < /dev/null 2>&1 |
			stamp > "$WORK/$size/speed-$n.log"
	done
done
for name in ${SAMPLED-tcp-two-65536 tcp-two-1024 tcp-two-trip}; do
	for size in $sizes; do
		LLVM2PHARO_ROOT=$LLVM2PHARO LINUX_PHARO_SRC=$ROOT/src LINUX_PHARO_BITCODE=$WORK/build/vmlinux.bc \
			LINUX_PHARO_SECTIONS=$WORK/build/arch/pharo/kernel/vmlinux.sections LINUX_PHARO_INITRD=$INITRD \
			LINUX_PHARO_COMMAND_LINE="$command_line speed_ms=8000 speed_only=$name" \
			"$PHARO_VM" --codeSize="$size" --headless "${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" \
			--no-default-preferences st "$LLVM2PHARO/scripts/load.st" "$HERE/sampled.st" \
			>> "$WORK/$size/sampled.log" 2>&1 || true
	done
done

# An older C library of the host may not know all of TCP_INFO: no host.log then.
if cc -O2 "$HERE/speed.c" -o "$WORK/speed-host" 2> "$WORK/host.log"; then
	{ uname -a; grep -m 1 -E 'model name|CPU part' /proc/cpuinfo || true
		speed_ms=500 timeout 300 "$WORK/speed-host" || true; } > "$WORK/host.log" 2>&1
fi
cd "$WORK"
# One word for each size.
"$HERE/report.py" $sizes
