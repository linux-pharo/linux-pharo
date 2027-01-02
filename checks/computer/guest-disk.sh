#!/bin/sh
# Put the program that starts a guest with /dev/kvm, and the guest's kernel,
# on a disk for check.py.
#
#   checks/computer/guest-disk.sh DISK
#
# Needs what tools/kvm/run.sh left in WORK/kvm. x86_64 only.
set -eu
[ $# -eq 1 ] || { echo "usage: $0 DISK" >&2; exit 2; }
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/versions.lock"
WORK=$(cd "${WORK:-$ROOT/work}" && pwd)
export LLVM2PHARO="${LLVM2PHARO:-$WORK/llvm2pharo}" PHARO_VM="${PHARO_VM:-$WORK/vm/pharo}"
export LLVM2PHARO_LIBLLVM="${LLVM2PHARO_LIBLLVM:-libLLVM.so.$CLANG_VERSION.1}"
files=$(mktemp -d)
trap 'rm -rf "$files"' EXIT
"$ROOT/tools/user/method-files.sh" "$files" "$WORK/kvm/boot"
chmod 755 "$files/boot"
cp "$WORK/kvm/guest.bzImage" "$files/bzImage"
"$ROOT/tools/computer/make-disk.sh" "$files" "$1" 32M
