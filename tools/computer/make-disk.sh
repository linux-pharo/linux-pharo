#!/bin/sh
# Make a disk for the computer: a file with an ext4 file system that holds
# the files of a directory. Nobody has to be root.
#
#   tools/computer/make-disk.sh DIRECTORY DISK SIZE
#
# SIZE is what mke2fs takes, for example 64M. Every file on the disk belongs
# to root, whoever runs this. Needs mke2fs and debugfs (e2fsprogs).
set -eu
[ $# -eq 3 ] || { echo "usage: $0 DIRECTORY DISK SIZE" >&2; exit 2; }
PATH=$PATH:/usr/sbin:/sbin
for program in mke2fs debugfs; do
	command -v "$program" > /dev/null || { echo "$0: missing: $program (e2fsprogs)" >&2; exit 3; }
done
rm -f "$2"
mke2fs -q -t ext4 -L pharo -E root_owner=0:0 -d "$1" "$2" "$3"
# mke2fs copies the owners too.
owners=$(mktemp)
trap 'rm -f "$owners"' EXIT
(cd "$1" && find . -mindepth 1) | sed 's/^\.//' | while IFS= read -r path; do
	echo "set_inode_field \"$path\" uid 0"
	echo "set_inode_field \"$path\" gid 0"
done > "$owners"
debugfs -w -f "$owners" "$2" > /dev/null 2>&1
