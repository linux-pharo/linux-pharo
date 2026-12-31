#!/bin/sh
# Run this directory's check, or its measurements, on a machine that has
# never run Pharo: download the project's VM (the release named in
# versions.lock) and the Pharo image (the one llvm2pharo names), then call
# check.sh or measure.sh.
#
#   checks/small-kernel/fresh-box.sh /path/to/llvm2pharo [check|measure]
#
# Needs curl, tar, unzip, clang with the wasm32 target, llvm-link and
# libLLVM. Linux on x86_64 or aarch64.
set -eu
[ $# -ge 1 ] || { echo "usage: $0 LLVM2PHARO [check|measure]" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$1")
what=${2:-check}
. "$HERE/../../versions.lock"

machine=$(uname -m)
[ "$machine" = arm64 ] && machine=aarch64
vm="$HERE/build/vm"
if [ ! -d "$vm" ]; then
	mkdir -p "$vm"
	archive="pharo-vm-linux-$machine.tar.gz"
	curl --fail --silent --show-error --location -o "$vm/$archive" \
		"https://github.com/linux-pharo/pharo-vm/releases/download/$PHARO_VM_RELEASE/$archive"
	tar -xzf "$vm/$archive" -C "$vm"
fi
PHARO_VM=$(find "$vm" -type f -name pharo -perm -u+x | head -1)
[ -n "$PHARO_VM" ] || { echo "no pharo launcher in the VM release $PHARO_VM_RELEASE" >&2; exit 1; }
[ -f "$LLVM2PHARO/build/image/Pharo.image" ] || "$LLVM2PHARO/scripts/get-image.sh"

# Where only versioned names are installed (clang-21), use the newest.
newest() {
	command -v "$1" >/dev/null 2>&1 && { echo "$1"; return; }
	ls /usr/bin/"$1"-[0-9]* 2>/dev/null | sort -t- -k2 -n | tail -1
}
export PHARO_VM LLVM2PHARO
export CLANG="${CLANG:-$(newest clang)}" LLVM_LINK="${LLVM_LINK:-$(newest llvm-link)}"
exec "$HERE/$what.sh"
