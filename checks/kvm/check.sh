#!/bin/sh
# Start guests on this machine's /dev/kvm from a Pharo image (the package
# LinuxPharo-Kvm), without any Linux in the image: run its SUnit tests.
#
#   LLVM2PHARO=/path/to/llvm2pharo checks/kvm/check.sh
#
#   PHARO_VM     the Pharo VM launcher (default: llvm2pharo's build/vm/pharo)
#   PHARO_IMAGE  the Pharo image, never modified
#                (default: llvm2pharo's build/image/Pharo.image)
#   NEED_KVM     when set to 1, a skipped test is a failure. Without it the
#                tests that need /dev/kvm are skipped where there is none
#
# Exit status: 0 when everything passed.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")
export LLVM2PHARO_ROOT="$LLVM2PHARO"
export LINUX_PHARO_SRC="$HERE/../../src"
exec timeout 300 "${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/run-tests.st"
