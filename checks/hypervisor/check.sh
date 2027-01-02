#!/bin/sh
# Run the tests of src/LinuxPharo-Hypervisor, src/LinuxPharo-Docker and
# src/LinuxPharo-GNS3. Their
# machines stand in for a kernel, so nothing is built or translated.
#
#   LLVM2PHARO=/path/to/llvm2pharo checks/hypervisor/check.sh
#
#   PHARO_VM     the Pharo VM launcher (default: llvm2pharo's build/vm/pharo)
#   PHARO_IMAGE  the Pharo image, never modified
#                (default: llvm2pharo's build/image/Pharo.image)
#
# Exit status: 0 when every test passed.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")
export LLVM2PHARO_ROOT="$LLVM2PHARO"
export LINUX_PHARO_SRC="$HERE/../../src"
"${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --headless \
	"${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" --no-default-preferences st \
	"$LLVM2PHARO/scripts/load.st" "$HERE/test.st"
