#!/bin/sh
# A Pharo image that answers the docker command (tools/machines/serve.sh) with
# one image more, "x86": a Linux for the image in which "docker" is Docker's
# own, in an ordinary Linux for x86_64 that kvmtool runs on /dev/kvm.
#
#   tools/kvmtool/serve.sh KVMTOOL GUEST
#   DOCKER_HOST=tcp://127.0.0.1:2375 docker run --device /dev/kvm -it x86 sh
#   / # docker run hello-world
#
# KVMTOOL and GUEST are as for run.sh. The image is WORK/x86.cpio, about 120
# MB, and every container has a copy, so each machine gets 512 MiB
# (LINUX_PHARO_MEMORY). x86_64 only, with a /dev/kvm that this user may open.
set -eu
[ $# -eq 2 ] || { echo "usage: $0 KVMTOOL GUEST" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
. "$ROOT/versions.lock"
KVMTOOL=$(realpath "$1")
GUEST=$(realpath "$2")
WORK=$(realpath "${WORK:-work}")
LINUX_SRC=${LINUX_SRC:-$WORK/linux}
out=$WORK/x86
base=$WORK/machines-net-kvm
mkdir -p "$out"
export WORK LINUX_PHARO_NETWORK=1 LINUX_PHARO_KVM=1 LINUX_PHARO_FRAGMENTS="$HERE/kernel.config"
export LINUX_PHARO_MEMORY="${LINUX_PHARO_MEMORY:-536870912}"

# The kernel, the C library and busybox, and no machine yet.
if [ ! -e "$base/initramfs.cpio" ]; then
	echo 'Smalltalk exit: 0' > "$out/nothing.st"
	START=$out/nothing.st "$ROOT/tools/machines/many.sh" > "$out/base.log" 2>&1 || { tail "$out/base.log" >&2; exit 1; }
fi
[ -d "/usr/lib/llvm-$CLANG_VERSION/bin" ] && PATH="/usr/lib/llvm-$CLANG_VERSION/bin:$PATH"
[ -d "$out/headers" ] ||
	make -s -C "$LINUX_SRC" ARCH=x86 O="$out/headers-build" INSTALL_HDR_PATH="$out/headers" headers_install > "$out/headers.log" 2>&1
"$HERE/build.sh" "$KVMTOOL" "$base/libc" "$out/headers" "$out/kvmtool"
"$ROOT/tools/user/program.sh" "$HERE/docker.c" "$out/docker" "$base/libc"

# A second archive behind that of busybox: its files take the place of others.
cat > "$out/files.list" <<LIST
dir /x86 0755 0 0
file /x86/docker $out/docker 0755 0 0
file /x86/docker-command.txt $HERE/docker-command.txt 0644 0 0
file /x86/lkvm $out/kvmtool/lkvm 0755 0 0
file /x86/vmlinuz $GUEST/vmlinuz 0644 0 0
file /x86/initramfs $GUEST/initramfs 0644 0 0
file /x86/disk.squashfs $GUEST/disk.squashfs 0644 0 0
slink /bin/docker /x86/docker 0777 0 0
LIST
"$base/gen_init_cpio" "$out/files.list" > "$out/files.cpio"
cat "$base/initramfs.cpio" "$out/files.cpio" > "$WORK/x86.cpio"
LINUX_PHARO_IMAGES="x86=$WORK/x86.cpio ${LINUX_PHARO_IMAGES:-}" exec "$ROOT/tools/machines/serve.sh"
