# Read by boot.sh and run.sh. DISK names the files of a machine's disks, with
# colons between them. This puts their absolute paths into DISKS, in the same
# form, and keeps each locked for as long as the calling script runs: two
# kernels that write to one file system destroy it.
DISKS=
take_disks() {
	fd=3
	old=$IFS
	IFS=:
	# Split at the colons and nowhere else.
	set -f
	set -- $1
	set +f
	IFS=$old
	for disk in "$@"; do
		[ -f "$disk" ] || { echo "$0: there is no disk $disk" >&2; exit 2; }
		[ "$fd" -le 9 ] || { echo "$0: more than seven disks" >&2; exit 2; }
		disk=$(realpath "$disk")
		eval "exec $fd<\"\$disk\""
		flock -n "$fd" || { echo "$0: another machine is using $disk" >&2; exit 2; }
		DISKS=$DISKS${DISKS:+:}$disk
		fd=$((fd + 1))
	done
}
