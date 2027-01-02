#!/bin/sh
# A Linux in the image that reaches the Internet through a gateway written in
# Pharo (VGGateway of mininet-pharo): it fetches a file of about a megabyte
# with wget and compares its hash with what this computer gets, and then
# serves a page with busybox httpd to curl on this computer. Nothing in it
# needs root.
#
#   ./build.sh fetch
#   tools/network/gateway.sh
#
# Takes the variables of pair.sh, and builds what it builds. Needs the
# Internet and curl. Exit status: 0 when every hash was the same and curl got
# the page.
#
#   GATEWAY_URL    the file to fetch (default: a release of GNU sed at Debian's archive)
#   GATEWAY_PORT   the port of 127.0.0.1 that leads to the machine's port 80
#                  (default: 18080)
#   GATEWAY_ALLOW  a block that the machine may reach besides the public
#                  Internet, such as 127.0.0.1/32; for a server of this
#                  computer
#   GATEWAY_URLS   instead of GATEWAY_URL: addresses and their SHA-256 hashes,
#                  all separated by spaces
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(realpath "${WORK:-work}")
state=$WORK/gateway
mkdir -p "$state"
rm -f "$state/ready" "$state/done" "$state/got"

if [ -z "${GATEWAY_URLS:-}" ]; then
	url=${GATEWAY_URL:-http://archive.debian.org/debian/pool/main/s/sed/sed_4.4.orig.tar.xz}
	curl --fail --silent --show-error -o "$state/expected" "$url"
	GATEWAY_URLS="$url $(sha256sum "$state/expected" | cut -d ' ' -f 1)"
fi

# The client outside: waits until the server in the machine is there.
(
	while [ ! -e "$state/ready" ]; do sleep 1; done
	sleep 1
	curl --silent --show-error --max-time 120 "http://127.0.0.1:$(cat "$state/ready")/" > "$state/got" || true
	echo "gateway: curl got: $(cat "$state/got")"
	: > "$state/done"
) &
client=$!
trap 'kill $client 2> /dev/null || true' EXIT

status=0
GATEWAY_STATE=$state GATEWAY_URLS=$GATEWAY_URLS GATEWAY_PORT=${GATEWAY_PORT:-18080} \
	START=$HERE/gateway.st "$HERE/pair.sh" || status=$?
[ "$status" = 0 ] && grep -q 'hello from Linux in Pharo' "$state/got" || status=1
exit $status
