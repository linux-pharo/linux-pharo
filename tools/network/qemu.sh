#!/bin/sh
# A Linux in the image and a Linux in QEMU on one switch. The cable to QEMU
# leaves the image by UDP (gns3-pharo): each pings the other, also with more
# than one Ethernet frame holds, and a megabyte goes there and back over TCP.
#
#   ./build.sh fetch
#   tools/network/qemu.sh
#
# Takes the variables of pair.sh, and builds what it builds. Needs
# qemu-system-aarch64 or qemu-system-x86_64, whichever is this computer, and
# cpio. Nothing in it needs root or a KVM. Exit status: 0 when the pings were
# answered and the file came back as it was.
#
#   GNS3_SRC  a checkout of gns3-pharo (default: WORK/gns3-pharo)
#   UBRIDGE   the program uBridge of GNS3. When set, it stands between the
#             image and QEMU, with a UDP tunnel to either side
#   UDP_PORT  the first of four UDP ports that are free (default: 20000)
#
# The system in QEMU is the kernel and the initial file system of Alpine
# Linux for starting over a network; qemu-init takes the place of its init.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(realpath "${WORK:-work}")
GNS3_SRC=$(realpath "${GNS3_SRC:-$WORK/gns3-pharo}")
first=${UDP_PORT:-20000}
machine=$(uname -m)
case "$machine" in
	x86_64)
		emulator="qemu-system-x86_64 -M q35 -cpu max" console=ttyS0
		kernel_hash=e0d2b6564c86a6979191387635e362b980ae948046dc0e4c85112064245adea2
		initramfs_hash=229a8c43670fb2bebcfa8d8970cd91db64475b96ac00e7b949f6b681ff61c878 ;;
	aarch64 | arm64)
		machine=aarch64
		emulator="qemu-system-aarch64 -M virt -cpu cortex-a72" console=ttyAMA0
		kernel_hash=76c75d9e2f489ff3616ab70108891d4a5966e5dd96065a4bd17f0738c213e85a
		initramfs_hash=bcb5d2b6662334fe1aaa75b1d04e0a7f66215bc8594b6f25e2c112c1b28dc2be ;;
	*) echo "qemu.sh: no system for $machine" >&2; exit 2 ;;
esac

out=$WORK/qemu
mkdir -p "$out"
get() {
	[ -e "$out/$1" ] || curl --fail --silent --show-error --location -o "$out/$1" \
		"https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/$machine/netboot-3.25.1/$1"
	echo "$2  $out/$1" | sha256sum --check --quiet
}
get vmlinuz-virt "$kernel_hash"
get initramfs-virt "$initramfs_hash"
# The kernel unpacks one archive after the other.
cp "$HERE/qemu-init" "$out/qemu-init"
(cd "$out" && echo qemu-init | cpio --quiet -o -H newc | gzip) > "$out/init.cpio.gz"
cat "$out/initramfs-virt" "$out/init.cpio.gz" > "$out/initramfs"

# PHARO and QEMU receive there; each sends to the other, or to uBridge.
PHARO=$first QEMU=$((first + 3))
to_qemu=$QEMU to_pharo=$PHARO
running=
trap 'for process in $running; do kill "$process" 2> /dev/null || true; done' EXIT
trap 'exit 130' INT TERM HUP
if [ -n "${UBRIDGE:-}" ]; then
	to_qemu=$((first + 1)) to_pharo=$((first + 2))
	cat > "$out/ubridge.ini" <<INI
[bridge0]
source_udp = $to_qemu:127.0.0.1:$PHARO
destination_udp = $to_pharo:127.0.0.1:$QEMU
INI
	"$UBRIDGE" -f "$out/ubridge.ini" > "$out/ubridge.log" 2>&1 &
	running="$running $!"
fi
# The list is split at its spaces.
$emulator -m 256 -display none -monitor none -serial "file:$out/console.log" -no-reboot \
	-kernel "$out/vmlinuz-virt" -initrd "$out/initramfs" -append "console=$console quiet rdinit=/qemu-init" \
	-device virtio-net-pci,netdev=net0,mac=52:54:00:00:00:02 \
	-netdev "dgram,id=net0,local.type=inet,local.host=127.0.0.1,local.port=$QEMU,remote.type=inet,remote.host=127.0.0.1,remote.port=$to_pharo" &
running="$running $!"

status=0
GNS3_PHARO_PACKAGES=$GNS3_SRC/src LINUX_PHARO_GROUPS="network lab" \
	LAB_LPORT=$PHARO LAB_RPORT=$to_qemu LAB_FILE=$out/project.json \
	START=$HERE/qemu.st "$HERE/pair.sh" || status=$?
echo "== the console of the machine in QEMU"
tr -d '\r' < "$out/console.log"
if [ "$status" = 0 ]; then
	grep -q '^qemu: done' "$out/console.log" && grep -q '4 packets received' "$out/console.log" || status=1
fi
exit $status
