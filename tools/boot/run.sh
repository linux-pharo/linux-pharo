#!/bin/sh
# Call start_kernel on the kernel kept in a run image (run-image.sh). Nothing
# is translated and nothing of LLVM is needed: only a Pharo VM and the image.
#
#   tools/boot/run.sh RUN.image [COMMAND LINE]
#
#   PHARO_VM  the Pharo VM launcher (default: pharo on PATH, or llvm2pharo's
#             build/vm/pharo when LLVM2PHARO is set)
#   INITRD    a cpio archive, not compressed, that the kernel unpacks as
#             its root file system (default: none). Its executables have
#             to be method files (tools/user/build.sh with METHOD_FILES=1):
#             this image cannot translate bitcode
#   INPUT     a file whose bytes are typed on the kernel's console before
#             it starts, followed by the end-of-file key (default: none)
#   DISK      files that are the machine's disks, with colons between them, as
#             in boot.sh (default: none)
#   KVM       as in boot.sh, but without one in the image, as in every minimal
#             image, there is none (GROUPS_TO_LOAD=kvm of run-image.sh)
#   NETWORK   when set to 1, the machine has a network card whose cable leads
#             to a gateway and through it to the Internet
#             (docs/design/network.md). Needs GROUPS_TO_LOAD=network
#   FORWARD   with NETWORK=1, ports of this computer that lead into the
#             machine, such as "8080:80 2222:22" (default: none)
#   DISK_RECORD  a file to write down everything that the kernel does to the
#             disks (LPRecordedDisk; default: none). Needs DEBUGGING=1 as well
#   SAMPLES   a file to write a report of where the time went to, after the
#             boot (LPKernelSampler; default: none). The image must have
#             been made with DEBUGGING=1
#   CODE_SIZE the room for the JIT's machine code, as the VM's --codeSize
#             takes it (default: 16m, the most the VM allows). The VM's own
#             1.25 MB is too small for a kernel and a shell: methods are
#             thrown out and compiled again all the time. In 8 MB it still
#             happens with TCP.
#   STACK_PAGE_SIZE  how much of the running calls of a task the VM keeps in
#             one piece (--stackPageSize, default: 8k). Calls in the kernel
#             are deep: with the VM's own 2 KB a loop of the shell leaves the
#             piece 90,000 times a second.
#   EDEN_SIZE room for new objects (--edenSize, default: 64m). With less than
#             that, the larger pieces of stack can make the garbage collector
#             several times slower; docs/measurements.md has the numbers.
#
# The image is not saved. The console, what is typed at a terminal, the errors
# and the exit status are those of boot.sh.
set -eu
[ $# -ge 1 ] || { echo "usage: $0 RUN.image [COMMAND LINE]" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
image=$(realpath "$1")
shift
if [ -z "${PHARO_VM:-}" ]; then
	PHARO_VM=pharo
	[ -z "${LLVM2PHARO:-}" ] || PHARO_VM=$LLVM2PHARO/build/vm/pharo
fi
initrd=
[ -z "${INITRD:-}" ] || initrd=$(realpath "$INITRD")
input=
[ -z "${INPUT:-}" ] || input=$(realpath "$INPUT")
. "$HERE/disks.sh"
[ -z "${DISK:-}" ] || take_disks "$DISK"
record=${DISK_RECORD:-}
if [ -z "${KVM:-}" ] && [ -c /dev/kvm ] && [ -r /dev/kvm ] && [ -w /dev/kvm ]; then KVM=1; fi
samples=
[ -z "${SAMPLES:-}" ] || samples=$(realpath "$SAMPLES")
case "$*$initrd$input$DISKS$record$samples${FORWARD:-}" in *"'"* | *'!'*) echo "run.sh: a command line or a path with ' or ! cannot be handed over yet" >&2; exit 2 ;; esac

# A minimal image cannot read environment variables and its st command
# takes one file, so the command line and the path of the initrd travel
# inside a script written here.
script=$(mktemp "${TMPDIR:-/tmp}/linux-pharo-run.XXXXXX")
terminal=
typing=false
if [ -z "$input" ] && [ -t 0 ]; then
	terminal=$(stty -g)
	typing=true
fi
trap '[ -z "$terminal" ] || stty "$terminal"; rm -f "$script" "$script.st"' EXIT
trap 'exit 130' INT TERM HUP
[ "$typing" = false ] || stty -icanon -echo
{
	echo "Smalltalk at: #LPCommandLine put: '$*'."
	echo "Smalltalk at: #LPInitrd put: '$initrd'."
	echo "Smalltalk at: #LPInput put: '$input'."
	echo "Smalltalk at: #LPTerminal put: $typing."
	echo "Smalltalk at: #LPDisks put: '$DISKS'."
	echo "Smalltalk at: #LPKvmWanted put: '${KVM:-}' = '1'."
	echo "Smalltalk at: #LPNetworkWanted put: '${NETWORK:-}' = '1'."
	echo "Smalltalk at: #LPForward put: '${FORWARD:-}'."
	echo "Smalltalk at: #LPDiskRecord put: '$record'."
	echo "Smalltalk at: #LPSamples put: '$samples'."
	echo "!"
	echo "'$HERE/run.st' asFileReference fileIn."
	echo "!"
} > "$script.st"
"$PHARO_VM" --codeSize="${CODE_SIZE:-16m}" --stackPageSize="${STACK_PAGE_SIZE:-8k}" \
	--edenSize="${EDEN_SIZE:-64m}" --headless "$image" --no-default-preferences st "$script.st"
