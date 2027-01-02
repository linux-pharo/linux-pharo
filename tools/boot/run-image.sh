#!/bin/sh
# Make a run image: Pharo's minimal image with a kernel built for ARCH=pharo
# in it and nothing of the translator. The kernel is translated once, in the
# full image, and written to a method file; the minimal image loads that file.
#
#   LLVM2PHARO=/path/to/llvm2pharo tools/boot/run-image.sh BUILD OUT.image
#
# BUILD is the kernel's build directory (see boot.sh). Next to OUT.image the
# script leaves OUT.lpmf, the method file. run.sh boots the image.
#
#   PHARO_VM            the Pharo VM launcher  (default: llvm2pharo's build/vm/pharo)
#   LINUX_PHARO_MEMORY  size of the linear memory in bytes (default: 64 MiB)
#   METHOD_FILE         a method file to load instead of translating BUILD's
#                       kernel; BUILD is then not read
#   GROUPS_TO_LOAD      what to load of BaselineOfLinuxPharo, separated by
#                       spaces (default: default, or debugging with DEBUGGING=1)
#   DEBUGGING           when set to 1, the image also holds the classes of
#                       LinuxPharo-Debugging, which run.sh's SAMPLES needs
#
# The minimal image is fetched into the llvm2pharo checkout when it has
# none. Functions that the kernel declares and nothing defines do not stop
# the loading: they are listed here, and run.sh names them at every boot.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
[ $# -eq 2 ] || { echo "usage: $0 BUILD OUT.image" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LLVM2PHARO=$(realpath "$LLVM2PHARO")
mkdir -p "$(dirname "$2")"
out=$(realpath "$2")
file=${out%.image}.lpmf
export PHARO_VM="${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}"

# The classes the kernel runs on, for both images: the one that translates
# puts the kernel's class under LPKernelMachine, and so does the one that loads.
preload=${out%.image}.preload.st
groups=${GROUPS_TO_LOAD:-$([ "${DEBUGGING:-}" = 1 ] && echo debugging || echo default)}
cat > "$preload" <<PRELOAD
[
Metacello new
	baseline: 'LinuxPharo';
	repository: 'tonel://$(realpath "$HERE/../../src")';
	load: #( $(printf "'%s' " $groups) ) ]
	on: MetacelloNotification
	do: [ :notification | notification resume ].
!
PRELOAD
export LLVM2PHARO_PRELOAD="$preload" LLVM2PHARO_SUPERCLASS=LPKernelMachine

if [ -n "${METHOD_FILE:-}" ]; then
	cp "$METHOD_FILE" "$file"
else
	build=$(realpath "$1")
	LLVM2PHARO_MEMORY="${LINUX_PHARO_MEMORY:-67108864}" "$LLVM2PHARO/scripts/method-file-write.sh" \
		"$build/vmlinux.bc" "$file" "$build/arch/pharo/kernel/vmlinux.sections"
fi
[ -e "$LLVM2PHARO/build/minimal-image/Pharo.image" ] || [ -n "${PHARO_MINIMAL_IMAGE:-}" ] ||
	"$LLVM2PHARO/scripts/get-minimal-image.sh" > /dev/null
LLVM2PHARO_LENIENT=1 LLVM2PHARO_GLOBAL=LPKernel "$LLVM2PHARO/scripts/method-file-image.sh" "$file" "$out"
rm -f "$preload"
