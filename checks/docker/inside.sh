#!/bin/sh
# docker in a guest: a container gets the socket of Docker, and the small
# docker command in it (tools/machines/docker.c) starts machines next to it,
# which the docker command of this computer sees too.
#
#   LINUX_PHARO_VOLUMES=/tmp tools/machines/serve.sh &
#   checks/docker/inside.sh tcp://127.0.0.1:2375
#
# Exit status: 0 when everything was as expected.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
export DOCKER_HOST=${1:?usage: inside.sh DOCKER_HOST-of-the-server}
work=$(mktemp -d)
trap 'docker rm -f outer inner > /dev/null 2>&1; rm -rf "$work"' EXIT
docker rm -f outer inner > /dev/null 2>&1 || true
failed=0
expect() {
	if [ "$2" = "$3" ]; then
		echo "ok      $1"
	else
		failed=1
		printf 'FAILED  %s\n--- expected\n%s\n--- got\n%s\n' "$1" "$2" "$3"
	fi
}
in_guest() { docker exec "$@" 2>&1; }

docker run -d --name outer -v /var/run/docker.sock:/var/run/docker.sock busybox sleep 1000 > /dev/null
expect "run" "hi" "$(in_guest outer docker run --rm busybox echo hi)"
expect "its exit status" "5" "$(in_guest outer sh -c 'docker run --rm busybox sh -c "exit 5"; echo $?')"
expect "standard input" "typed" "$(echo typed | in_guest -i outer docker run -i --rm busybox cat)"
in_guest outer docker run -d --name inner -e A=1 busybox sh -c 'echo ready; sleep 1000' > /dev/null
expect "outside sees what was started inside" "inner" "$(docker ps -f name=inner --format '{{.Names}}')"
sleep 2
expect "logs" "ready" "$(in_guest outer docker logs inner)"
expect "exec" "1" "$(in_guest outer docker exec inner sh -c 'echo $A')"
# Times go on between the two.
plain() { sed -E 's/(Less than a second|About a minute|[0-9]+ (seconds?|minutes))( ago)?/TIME/g; s/ +/ /g'; }
expect "ps prints what the real docker command prints" "$(docker ps -a | plain)" "$(in_guest outer docker ps -a | plain)"
expect "a command that is not there" "$(docker run --rm busybox nope 2>&1 || echo $?)" "$(in_guest outer sh -c 'docker run --rm busybox nope 2>&1; echo $?')"
python3 "$HERE/terminal.py" docker exec -it outer sh > "$work/shown" <<'STEPS' || true
expect / # 
type docker run --rm -it busybox sh\r
expect busybox sh\r\n
expect / # 
type stty size\r
expect 24 80\r\n/ # 
size 30 100
pause 3
type stty size\r
expect 30 100\r\n/ # 
type exit 3\r
expect / # 
type exit $?\r
STEPS
expect "a shell in a shell on a terminal" "  = 3" "$(tail -n 1 "$work/shown")"
expect "stop and rm" "inner inner" "$(in_guest outer sh -c 'docker stop -t 0 inner; docker rm inner' | tr '\n' ' ' | sed 's/ $//')"
exit $failed
