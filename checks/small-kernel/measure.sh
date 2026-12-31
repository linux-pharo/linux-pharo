#!/bin/sh
# Measure what the machine costs, with the small kernel of this directory:
# a task switch, the interrupt flag, delivering an interrupt, the clock, how
# late the timer comes, the CPU an idle machine uses. One line per number.
# Run it on a machine that does nothing else; it takes about a minute.
#
#   LLVM2PHARO=/path/to/llvm2pharo checks/small-kernel/measure.sh
#
# The other settings are in env.sh.
set -eu
. "$(dirname "$0")/env.sh"

build_image
pharo "$BUILD/check.image" st "$HERE/measure.st"
