#!/bin/sh
# Start the guest that guest.sh made with a kvmtool on this machine, and say
# how long it took.
#
#   start.sh LKVM OUT
#
# The arguments of kvmtool are the lines of guest-command.txt, which the
# Linux in the image uses too.
#   COMMAND   another file with arguments
#   STRACE    a command in front of kvmtool's (default: none)
#   TIMEOUT   seconds until it is ended (default: 300)
set -eu
[ $# -eq 2 ] || { echo "usage: $0 LKVM OUT" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
LKVM=$(realpath "$1")
cd "$2"
IFS='
'
# shellcheck disable=SC2046
set -- $(cat "${COMMAND:-$HERE/guest-command.txt}")
unset IFS
started=$(date +%s%N)
status=0
# shellcheck disable=SC2086
timeout "${TIMEOUT:-300}" ${STRACE:-} "$LKVM" "$@" < /dev/null || status=$?
echo "outside: kvmtool ended with $status after $((($(date +%s%N) - started) / 1000000)) ms"
