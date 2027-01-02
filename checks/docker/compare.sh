#!/bin/sh
# Run the same docker commands against the Docker daemon of this computer and
# against a server of the hypervisor, and compare what they print and how they
# exit.
#
#   tools/machines/serve.sh &                      # or with PUBLISH=1
#   checks/docker/compare.sh tcp://127.0.0.1:2375
#
# The docker command of this computer talks to both. busybox is pulled for the
# daemon when it is not there. Only containers whose names begin with lp- are
# made and removed.
#
# The server has to share the directory for temporary files, in which the steps
# make the volumes (LINUX_PHARO_VOLUMES=/tmp).
#
#   OUT     where real.txt and ours.txt are written (default: a new directory)
#   PORTS   1 to compare a published port too, with curl
#
# Exit status: 0 when the two are the same.
set -eu
export TMPDIR=${TMPDIR:-/tmp}
HERE=$(cd "$(dirname "$0")" && pwd)
ours=${1:?usage: compare.sh DOCKER_HOST-of-the-server}
OUT=${OUT:-$(mktemp -d)}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)

# Ids and times differ from one run to the next, and from one daemon to the
# other. Docker before 29 calls a running container that rm refuses "/name",
# and ends the reason why a command could not be started with ": unknown";
# Docker 29 says more about where it went wrong.
normalize() {
	sed -E \
		-e 's/[0-9a-f]{64}/ID/g' \
		-e 's/\b[0-9a-f]{12}\b/ID/g' \
		-e 's#(cannot remove container )"/#\1"#' \
		-e 's/^(.*OCI runtime (exec|create) failed.*): unknown/\1/' \
		-e 's/error during container init: //' \
		-e "s#$TMPDIR/tmp\.[A-Za-z0-9]+#WORK#g" \
		-e 's/(Less than a second|About a minute|About an hour|[0-9]+ (seconds?|minutes|hours))/TIME/g'
}

docker image inspect busybox > /dev/null 2>&1 || docker pull -q busybox > /dev/null
echo "compare: the daemon is Docker $(docker version --format '{{.Server.Version}}')"
sh "$HERE/steps.sh" | normalize > "$OUT/real.txt"
# The pipe is open until this script ends, and with it the forwarder.
rm -f "$OUT/open" "$OUT/docker.sock"
mkfifo "$OUT/open"
"$HERE/forward.py" "$OUT/docker.sock" "${ours##*:}" < "$OUT/open" &
exec 3> "$OUT/open"
DETACH_HOST=unix://$OUT/docker.sock DOCKER_HOST=$ours sh "$HERE/steps.sh" | normalize > "$OUT/ours.txt"
exec 3>&-
rm -f "$OUT/open" "$OUT/docker.sock"
echo "compare: $(grep -c '^\$ docker' "$OUT/real.txt") commands, output in $OUT"
diff -u "$OUT/real.txt" "$OUT/ours.txt" && echo "compare: the same"
