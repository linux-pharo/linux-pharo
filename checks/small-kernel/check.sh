#!/bin/sh
# Check the machine a kernel runs on (src/LinuxPharo-Machine) with the small
# kernel of this directory: compile it, translate it, run the SUnit tests,
# then save the image while the kernel runs and go on after opening it again.
#
#   LLVM2PHARO=/path/to/llvm2pharo checks/small-kernel/check.sh
#
# The other settings are in env.sh. Exit status: 0 when everything passed.
set -eu
. "$(dirname "$0")/env.sh"

build_image

echo "== SUnit"
pharo "$BUILD/check.image" st "$HERE/run-tests.st"

echo "== saving the image while the kernel runs"
cp "$BUILD/check.image" "$BUILD/resume.image"
cp "$BUILD/check.changes" "$BUILD/resume.changes"
log="$BUILD/save-resume.log"
pharo "$BUILD/resume.image" st "$HERE/save-resume.st" | tee "$log"
opened=0
while ! grep -q '^save-resume: done' "$log"; do
	opened=$((opened + 1))
	[ "$opened" -le 2 ] || { echo "save-resume: the image did not finish after being opened twice" >&2; exit 1; }
	sleep 3		# the kernel's clock must not count this
	pharo "$BUILD/resume.image" st "$HERE/continue.st" | tee -a "$log"
done
grep -q '^save-resume: done, passed' "$log"
[ "$opened" -eq 2 ] || { echo "save-resume: the image was opened $opened times, not twice" >&2; exit 1; }
echo "== all passed"
