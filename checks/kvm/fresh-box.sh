#!/bin/sh
# Run check.sh on a machine that has never run Pharo: download the
# project's VM (the release named in versions.lock) and the Pharo image
# (the one llvm2pharo names) first.
#
#   checks/kvm/fresh-box.sh /path/to/llvm2pharo
#
# Needs curl, tar and unzip. Linux on x86_64 or aarch64.
set -eu
[ $# -eq 1 ] || { echo "usage: $0 LLVM2PHARO" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$1")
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
export PHARO_VM LLVM2PHARO
exec "$HERE/check.sh"
