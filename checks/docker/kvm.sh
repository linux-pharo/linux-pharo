#!/bin/sh
# docker run --device /dev/kvm: a program in a container starts a guest on the
# real CPU, and prints what the same program prints in a container of Docker.
#
#   LINUX_PHARO_KVM=1 LINUX_PHARO_VOLUMES=/tmp tools/machines/serve.sh &
#   checks/docker/kvm.sh tcp://127.0.0.1:2375
#
# x86_64 only, with a /dev/kvm that this user may open. The program is
# tools/kvm/kvm.c, compiled for this computer and for the Linux in the image,
# and both get it with -v.
#
#   WORK    where build.sh has put its sources and many.sh the C library
#           (default: ./work)
#
# Exit status: 0 when the two are the same.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
ours=${1:?usage: kvm.sh DOCKER_HOST-of-the-server}
WORK=$(realpath "${WORK:-work}")
. "$ROOT/versions.lock"
[ ! -d "/usr/lib/llvm-$CLANG_VERSION/bin" ] || PATH=/usr/lib/llvm-$CLANG_VERSION/bin:$PATH
libc=$(ls -d "$WORK"/machines*/libc | head -n 1)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
make -s -C "$WORK/linux" ARCH=x86 O="$out/x86" INSTALL_HDR_PATH="$out/headers" headers_install > /dev/null
"${HOSTCC:-cc}" -O2 -static -o "$out/real" "$ROOT/tools/kvm/kvm.c"
HEADERS=$out/headers/include "$ROOT/tools/user/program.sh" "$ROOT/tools/kvm/kvm.c" "$out/ours" "$libc" > /dev/null
# Not as process 1, to which a signal without a handler does nothing.
in_container() {
	timeout 120 docker run --rm --name lp-kvm --device /dev/kvm -v "$out:/k" busybox sh -c "$1; echo \$?" 2>&1 || echo "docker run: $?"
}
echo "== Docker"
in_container /k/real | tee "$out/real.txt"
echo "== the image"
export DOCKER_HOST=$ours
in_container /k/ours | tee "$out/ours.txt"
docker rm -f lp-kvm > /dev/null 2>&1 || true
# In the image one more line follows, about memory that only a program there
# can name by mistake.
same() { sed -n '/^Hello/,/a child of fork/p;$p' "$1"; }
[ "$(same "$out/real.txt" | wc -l)" -gt 2 ] && [ "$(same "$out/real.txt")" = "$(same "$out/ours.txt")" ] && echo "kvm: the same"
