#!/bin/sh
# A disk that outlasts the kernel: boot from it, write, restart, read, and
# let the power fail at many moments while a program writes.
#
#   checks/disk/check.sh
#
# Needs what these leave in WORK (default: work/ of this repository), and
# mke2fs, debugfs and e2fsck (e2fsprogs):
#
#   ./build.sh fetch && KERNEL_FEATURES=computer ./build.sh build
#
#   FAILURES  at how many moments the power fails (default: 10: with the
#             flushes left out, 23 of 30 broke the disk)
#
# The logs and the disks are in WORK/disk. Exit status: 0 when everything
# that was written is there.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
. "$ROOT/versions.lock"
WORK=$(cd "${WORK:-$ROOT/work}" && pwd)
export WORK
export LLVM2PHARO="${LLVM2PHARO:-$WORK/llvm2pharo}" PHARO_VM="${PHARO_VM:-$WORK/vm/pharo}"
export LLVM2PHARO_LIBLLVM="${LLVM2PHARO_LIBLLVM:-libLLVM.so.$CLANG_VERSION.1}"
PATH=$PATH:/usr/sbin:/sbin
[ ! -d "/usr/lib/llvm-$CLANG_VERSION/bin" ] || PATH=/usr/lib/llvm-$CLANG_VERSION/bin:$PATH
OUT=$WORK/disk
mkdir -p "$OUT"
rm -f "$OUT"/*.log "$OUT"/*.img

echo "== the run image and the disk"
DEBUGGING=1 "$ROOT/tools/boot/run-image.sh" "$WORK/build-computer" "$OUT/vmlinux.image" > "$OUT/run-image.log" 2>&1 ||
	{ tail -n 20 "$OUT/run-image.log"; exit 1; }
"$ROOT/tools/computer/system.sh" "$OUT/system"
rm "$OUT/system/sbin/init"
cp "$HERE/init" "$OUT/system/sbin/init"
echo 0 > "$OUT/system/starts"
"$ROOT/tools/computer/make-disk.sh" "$OUT/system" "$OUT/disk.img" 32M
truncate -s 64K "$OUT/counter.img"

run() {
	log=$1
	shift
	DISK=$OUT/disk.img:$OUT/counter.img timeout "${BOOT_TIMEOUT:-300}" \
		"$ROOT/tools/boot/run.sh" "$OUT/vmlinux.image" console=pharo root=/dev/pda "$@" < /dev/null 2>&1 |
		tr -d '\r' | tee "$OUT/$log"
}
failed=0
expect() {
	if grep -q -F -e "$2" "$OUT/$1"; then echo "found:   $2"; else echo "MISSING: $2"; failed=1; fi
}
sound() {
	if e2fsck -fn "$OUT/disk.img" > "$OUT/e2fsck.log" 2>&1; then
		echo "the host's e2fsck finds nothing wrong"
	else
		cat "$OUT/e2fsck.log"
		failed=1
	fi
}

echo "== write, restart, read"
run restart.log
[ "$(grep -c 'Linux version' "$OUT/restart.log")" = 2 ] || { echo "the kernel did not start twice"; failed=1; }
expect restart.log "pda: 65536 sectors of 512 bytes"
expect restart.log "disk: start 0, root is /dev/root / ext4"
expect restart.log "disk: start 1, root is /dev/root / ext4"
expect restart.log "disk: kept: written before the restart"
expect restart.log "disk: 50 files, the last says: file 49"
sound
[ "$(debugfs -R 'cat /kept' "$OUT/disk.img" 2> /dev/null)" = "written before the restart" ] ||
	{ echo "the host does not find the file"; failed=1; }

echo "== the power fails while a program writes"
cp "$OUT/disk.img" "$OUT/before.img"
DISK_RECORD=$OUT/record run writer.log
expect writer.log "disk: 60 rounds written"
"$HERE/crash.py" "$OUT/record" "$OUT/before.img" "$OUT/crashed.img" "${FAILURES:-10}" || failed=1

echo "== and the kernel repairs it at the next start"
run repaired.log init=/bin/ash -- -c '"ls /many | wc -l; echo disk: went on; poweroff -f"'
expect repaired.log "EXT4-fs (pda): recovery complete"
expect repaired.log "disk: went on"

echo "== a disk that may not be written, and one that is in use"
chmod a-w "$OUT/disk.img"
if [ ! -w "$OUT/disk.img" ]; then
	run read-only.log init=/bin/ash -- -c '"echo x > /x; echo disk: wrote: $?; poweroff -f"'
	expect read-only.log "pda: 65536 sectors of 512 bytes, read only"
	expect read-only.log "disk: wrote: 1"
fi
chmod u+w "$OUT/disk.img"
exec 8< "$OUT/disk.img"
flock 8
run locked.log || true
expect locked.log "another machine is using"
exit $failed
