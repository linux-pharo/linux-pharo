#!/bin/sh
# Three machines that run Linux, two switches and a slow cable between the
# switches: every machine pings every other, and the times are a table.
#
#   ./build.sh fetch
#   tools/network/pingall.sh
#
# Takes the variables of pair.sh, and builds what it builds. Exit status: 0
# when every ping was answered.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
START=$HERE/pingall.st exec "$HERE/pair.sh"
