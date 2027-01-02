#!/bin/sh
# Make the guest: Alpine Linux for x86_64 with its own kernel, Docker's
# static programs, and two images as files.
#
#   tools/kvmtool/guest.sh OUT
#
# OUT receives vmlinuz, initramfs and disk.squashfs. Runs programs that it
# downloads, as root in a chroot: meant for a machine that is thrown away
# afterwards (.github/workflows/docker-inside.yml). Needs sudo, squashfs-tools
# and a docker that can pull the two images.
set -eu
[ $# -eq 1 ] || { echo "usage: $0 OUT" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/versions.lock"
mkdir -p "$1"
OUT=$(realpath "$1")
ROOT=$OUT/root
cd "$OUT"

sudo rm -rf "$ROOT"
mkdir "$ROOT"
curl -fsSL -o alpine.tar.gz "$ALPINE_URL"
echo "$ALPINE_SHA256  alpine.tar.gz" | sha256sum -c -
curl -fsSL -o docker.tgz "$DOCKER_URL"
sudo tar -xzf alpine.tar.gz -C "$ROOT"
sudo cp /etc/resolv.conf "$ROOT/etc/resolv.conf"
# What mkinitfs puts into the first file system: the disk and its format.
sudo mkdir -p "$ROOT/etc/mkinitfs"
echo 'features="base squashfs virtio"' | sudo tee "$ROOT/etc/mkinitfs/mkinitfs.conf" > /dev/null
sudo chroot "$ROOT" /bin/sh -c 'apk add --no-cache alpine-base iptables linux-virt' > apk.log 2>&1 ||
	{ tail apk.log >&2; exit 1; }
sudo chroot "$ROOT" /bin/sh -c 'mkinitfs $(ls /lib/modules)' >> apk.log 2>&1
sudo cp "$ROOT/boot/vmlinuz-virt" vmlinuz
sudo cp "$ROOT/boot/initramfs-virt" initramfs
sudo chown "$(id -u)" vmlinuz initramfs
sudo rm -rf "$ROOT"/boot/* "$ROOT/etc/resolv.conf"

sudo tar -xzf docker.tgz --strip-components=1 -C "$ROOT/usr/bin"
sudo mkdir -p "$ROOT/images"
for image in hello-world alpine; do
	docker pull -q --platform linux/amd64 $image
	docker save $image | sudo tee "$ROOT/images/$image.tar" > /dev/null
done
sudo cp "$HERE/guest/inittab" "$ROOT/etc/inittab"
sudo install -m 0755 "$HERE"/guest/*.sh "$ROOT/root/"
"${HOSTCC:-cc}" -O2 -Wall -static -o agent "$HERE/guest/agent.c" -lutil
sudo install -m 0755 agent "$ROOT/root/agent"
echo guest | sudo tee "$ROOT/etc/hostname" > /dev/null
for service in devfs dmesg mdev; do sudo ln -sf /etc/init.d/$service "$ROOT/etc/runlevels/sysinit/"; done
for service in modules sysctl hostname bootmisc; do sudo ln -sf /etc/init.d/$service "$ROOT/etc/runlevels/boot/"; done

rm -f disk.squashfs
sudo mksquashfs "$ROOT" disk.squashfs -comp xz -b 256K -noappend -quiet -no-progress
sudo chown "$(id -u)" disk.squashfs
ls -l vmlinuz initramfs disk.squashfs
