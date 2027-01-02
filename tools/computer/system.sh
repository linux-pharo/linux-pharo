#!/bin/sh
# Collect the files of the computer's disk in a directory: a busybox, its
# names, and the directories a kernel and an init expect.
#
#   tools/computer/system.sh DIRECTORY
#
# Needs what "./build.sh fetch" left in WORK (default: work/ of this
# repository), and the C library in WORK/libc, which is built when it is not
# there. The programs are method files, so that the image that runs them
# needs no translator.
#
# The configuration of the system itself, /etc, is etc/ next to this script.
#
#   CLANG, HOSTCC, LLVM_AR, LLVM_LINK   as for tools/user/busybox.sh
#   LLVM2PHARO, PHARO_VM                (default: those in WORK)
set -eu
[ $# -eq 1 ] || { echo "usage: $0 DIRECTORY" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
WORK=$(cd "${WORK:-$ROOT/work}" && pwd)
LLVM2PHARO=${LLVM2PHARO:-$WORK/llvm2pharo}
PHARO_VM=${PHARO_VM:-$WORK/vm/pharo}
export LLVM2PHARO PHARO_VM
busybox=$WORK/busybox-computer
[ -e "$WORK/libc/lib/libc.a" ] || "$ROOT/tools/user/musl.sh" "${MUSL_SRC:-$WORK/musl-pharo}" "$WORK/libc" > /dev/null
# Always asked: make knows what is up to date, but not a changed configuration.
base=$ROOT/tools/machines/busybox.config
if ! cat "$base" "$HERE/busybox.config" | cmp -s - "$busybox/asked.config"; then
	rm -rf "$busybox"
	FRAGMENTS=$HERE/busybox.config CONFIG=$base \
		"$ROOT/tools/user/busybox.sh" "${BUSYBOX_SRC:-$WORK/busybox-src}" "$WORK/libc" "$busybox" > /dev/null
	"$ROOT/tools/user/method-files.sh" "$busybox/method-files" "$busybox/busybox" > "$busybox/method-files.log"
	cat "$base" "$HERE/busybox.config" > "$busybox/asked.config"
fi

rm -rf "$1"
for directory in bin sbin usr/bin usr/sbin dev proc sys root home tmp run mnt var/log; do
	mkdir -p "$1/$directory"
done
cp "$busybox/method-files/busybox" "$1/bin/busybox"
chmod 755 "$1/bin/busybox"
while IFS= read -r name; do
	ln -s /bin/busybox "$1$name"
done < "$busybox/busybox.links"
cp -R "$HERE/etc" "$1/etc"
find "$1/etc" -name '._*' -delete
find "$1/etc" -type d -exec chmod 755 {} +
find "$1/etc" -type f -exec chmod go+rX,go-w {} +
chmod 600 "$1/etc/shadow"
chmod 700 "$1/root"
ln -s ../proc/mounts "$1/etc/mtab"
. "$ROOT/versions.lock"
cat > "$1/etc/os-release" <<RELEASE
NAME="linux-pharo"
ID=linux-pharo
PRETTY_NAME="linux-pharo (musl, busybox $BUSYBOX_VERSION)"
HOME_URL="https://github.com/linux-pharo"
RELEASE
