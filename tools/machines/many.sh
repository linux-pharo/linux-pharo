#!/bin/sh
# Many machines of one kernel in one image, through LPHypervisor: each boots
# to the prompt of its shell and answers a command on its own console; three
# are stopped and the others answer; one computes without end and the others
# answer; three more run a command and end. Everything is built that is not
# there yet.
#
#   ./build.sh fetch
#   tools/machines/many.sh [N]          (default: 10)
#
# Printed at the end: how many machines are at their prompts, the resident
# memory of Pharo before the first machine and with all of them, the seconds
# from the first start to the last prompt, and the CPU time of the VM during
# ten seconds in which nothing is typed. Exit status: 0 when every check
# passed.
#
#   WORK         where build.sh has put its sources; what is built here goes
#                to WORK/machines (default: ./work)
#   LINUX_SRC, LLVM2PHARO, MUSL_SRC, BUSYBOX_SRC, PHARO_VM
#                as build.sh takes them (default: those in WORK)
#   PHARO_IMAGE  the Pharo image, never modified (default: llvm2pharo's)
#   LINUX_PHARO_MEMORY  of each machine, in bytes (default: 64 MiB)
#   LINUX_PHARO_NETWORK  1 builds a kernel and a busybox with the network, and
#                loads the switch and the gateway of mininet-pharo (MININET_SRC,
#                default: WORK/mininet-pharo), for serve.sh to publish ports;
#                it goes to WORK/machines-net
#   LINUX_PHARO_KVM  1 builds a kernel with /dev/kvm, for serve.sh, and loads
#                LinuxPharo-Kvm; it goes to a directory of its own too
#   LINUX_PHARO_FRAGMENTS  files with more options for the kernel, with spaces
#                between them (when it is built the first time)
#   START        another script than many.st, which gets the translated
#                kernel and the initial RAM file system (serve.sh)
#
# Needs what build.sh needs.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
count=${1:-10}
WORK=$(realpath "${WORK:-work}")
LINUX_SRC=${LINUX_SRC:-$WORK/linux}
MUSL_SRC=${MUSL_SRC:-$WORK/musl-pharo}
BUSYBOX_SRC=${BUSYBOX_SRC:-$WORK/busybox-src}
LLVM2PHARO=$(realpath "${LLVM2PHARO:-$WORK/llvm2pharo}")
PHARO_VM=${PHARO_VM:-$WORK/vm/pharo}
export LLVM="${LLVM:-1}" LLVM2PHARO PHARO_VM
# Where Debian and Ubuntu put clang and libLLVM, as in build.sh
. "$ROOT/versions.lock"
llvm=/usr/lib/llvm-$CLANG_VERSION
[ ! -d "$llvm/bin" ] || PATH=$llvm/bin:$PATH
if [ -z "${LLVM2PHARO_LIBLLVM:-}" ] && [ -e "$llvm/lib/libLLVM.so.$CLANG_VERSION.1" ]; then
	export LLVM2PHARO_LIBLLVM="$llvm/lib/libLLVM.so.$CLANG_VERSION.1"
fi

network=${LINUX_PHARO_NETWORK:-}
kvm=${LINUX_PHARO_KVM:-}
out=$WORK/machines${network:+-net}${kvm:+-kvm}
mkdir -p "$out"
# The kernel that build.sh builds lacks what the agent asks for: another one.
fragments=$ROOT/tools/machines/kernel.config
busybox_fragments=
build=$out/build
if [ -n "$network" ]; then
	fragments="$fragments $ROOT/experiments/kernel-features/fragments/net.config $ROOT/tools/network/kernel.config"
	busybox_fragments=$ROOT/tools/network/busybox.config
	MININET_SRC=$(realpath "${MININET_SRC:-$WORK/mininet-pharo}")
	export MININET_PHARO_PACKAGES="$MININET_SRC/src"
fi
[ -z "$kvm" ] || fragments="$fragments $ROOT/experiments/kernel-features/fragments/kvm.config"
fragments="$fragments ${LINUX_PHARO_FRAGMENTS:-}"
[ -e "$build/vmlinux.bc" ] || FRAGMENTS=$fragments "$ROOT/tools/boot/build.sh" "$LINUX_SRC" "$build" > "$out/build.log" 2>&1
[ -e "$out/libc/lib/libc.a" ] || "$ROOT/tools/user/musl.sh" "$MUSL_SRC" "$out/libc" > "$out/libc.log" 2>&1
[ -e "$out/busybox/busybox" ] || CONFIG=$HERE/busybox.config FRAGMENTS=$busybox_fragments "$ROOT/tools/user/busybox.sh" "$BUSYBOX_SRC" "$out/libc" "$out/busybox" > "$out/busybox.log" 2>&1
"$ROOT/tools/user/program.sh" "$HERE/agent.c" "$out/agent" "$out/libc" "$HERE/tasks.c" > "$out/agent.log" 2>&1 || { cat "$out/agent.log" >&2; exit 1; }

# The docker command, for a machine that gets Docker's socket.
"$ROOT/tools/user/program.sh" "$HERE/docker.c" "$out/docker" "$out/libc" > "$out/docker.log" 2>&1 || { cat "$out/docker.log" >&2; exit 1; }

# A shell on the console, and these commands.
[ -e "$out/gen_init_cpio" ] || "${HOSTCC:-cc}" -O1 -o "$out/gen_init_cpio" "$LINUX_SRC/scripts/gen_init_cpio.c"
{
	echo "dir /dev 0755 0 0"
	echo "nod /dev/console 0600 0 0 c 5 1"
	echo "nod /dev/null 0666 0 0 c 1 3"
	echo "nod /dev/urandom 0444 0 0 c 1 9"
	echo "dir /proc 0755 0 0"
	echo "dir /root 0700 0 0"
	echo "dir /tmp 1777 0 0"
	echo "dir /etc 0755 0 0"
	echo "dir /home 0755 65534 65534"
	echo "file /etc/passwd $HERE/passwd 0644 0 0"
	echo "file /etc/group $HERE/group 0644 0 0"
	echo "file /init $ROOT/tools/network/init 0755 0 0"
	sed 's|/[^/]*$||' "$out/busybox/busybox.links" | sort -u | while read -r directory; do
		while [ -n "$directory" ]; do
			echo "dir $directory 0755 0 0"
			directory=${directory%/*}
		done
	done | sort -u
	echo "file /bin/busybox $out/busybox/busybox 0755 0 0"
	sed 's|.*|slink & /bin/busybox 0777 0 0|' "$out/busybox/busybox.links"
	echo "file /bin/docker $out/docker 0755 0 0"
} | awk '!seen[$0]++' > "$out/initramfs.list"
"$out/gen_init_cpio" "$out/initramfs.list" > "$out/initramfs.cpio"

export LLVM2PHARO_ROOT="$LLVM2PHARO" LINUX_PHARO_SRC="$ROOT/src" LINUX_PHARO_MACHINES="$count"
export LINUX_PHARO_BITCODE="$build/vmlinux.bc"
export LINUX_PHARO_SECTIONS="$build/arch/pharo/kernel/vmlinux.sections"
export LINUX_PHARO_INITRD="$out/initramfs.cpio" LINUX_PHARO_AGENT="$out/agent"
exec "$PHARO_VM" --codeSize="${CODE_SIZE:-16m}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/kernel.st" "${START:-$HERE/many.st}"
