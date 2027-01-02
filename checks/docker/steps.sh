#!/bin/sh
# The steps that compare.sh runs against two Docker daemons. For each command:
# the command, what it wrote to its standard output and error, and its exit
# status. Ids and times are replaced afterwards, by compare.sh.
#
#   DOCKER_HOST=... checks/docker/steps.sh
#
# PORTS=1 adds the steps of a published port (a server with a network).
set -u
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

d() {
	printf '$ docker'
	printf ' %s' "$@"
	printf '\n'
	timeout 300 docker "$@" > "$work/out" 2> "$work/err"
	status=$?
	sed 's/^/  | /' "$work/out"
	sed 's/^/  ! /' "$work/err"
	echo "  = $status"
}

# Both standard output and error, in one and sorted: a guest of the
# hypervisor has one console, and what a program writes to its standard error
# comes out on the standard output of the docker command.
merged() {
	printf '$ docker'
	printf ' %s' "$@"
	printf '  (output and error together, sorted)\n'
	timeout 300 docker "$@" > "$work/out" 2>&1
	status=$?
	sort "$work/out" | sed 's/^/  | /'
	echo "  = $status"
}

# Wait, without a word, until the container has written a line that holds $2,
# as often as $3 says (once).
await() {
	tries=0
	until [ "$(docker logs "$1" 2> /dev/null | grep -c "$2")" -ge "${3:-1}" ]; do
		tries=$((tries + 1))
		[ "$tries" -lt 600 ] || { echo "  never: $1 wrote $2"; return 1; }
		sleep 0.5
	done
}

docker rm -f lp-a lp-b lp-c lp-e lp-f lp-p lp-r lp-t lp-w > /dev/null 2>&1

echo "# run, in the foreground"
d run --rm busybox echo hello
d run --rm busybox sh -c 'exit 3'
d run --rm busybox sh -c 'echo one; echo two'
merged run --rm busybox sh -c 'echo out; echo err >&2; exit 4'

echo "# a container that stays after its end"
d run --name lp-a busybox echo kept
d logs lp-a
d ps -a -f name=lp-a --format '{{.Names}} {{.Image}} {{.Command}} {{.Status}}'
d inspect -f '{{.State.Status}} {{.State.Running}} {{.State.ExitCode}} {{.Name}} {{.Config.Image}} {{.Config.Cmd}} {{.HostConfig.AutoRemove}} [{{.State.Error}}]' lp-a
d rm lp-a
d rm lp-a

echo "# run -d, logs, stop, start again, rm -f"
d run -d --name lp-b busybox sh -c 'echo hello; sleep 600'
await lp-b hello
d logs lp-b
d ps -f name=lp-b --format '{{.Names}} {{.Command}} {{.Status}}'
d rm lp-b
d run --name lp-b busybox true
d stop -t 2 lp-b
d inspect -f '{{.State.ExitCode}} {{.State.Status}}' lp-b
d logs lp-b
d stop lp-b
d kill lp-b
d start lp-b
await lp-b hello 2
d logs lp-b
d kill lp-b
d wait lp-b
d logs lp-b
d rm -f lp-b
d logs lp-b

echo "# logs -f, --tail"
d run -d --name lp-f busybox sh -c 'for i in 1 2 3; do echo line $i; sleep 1; done'
d logs -f lp-f
d logs --tail 1 lp-f
d wait lp-f
d rm lp-f

echo "# wait"
d run -d --name lp-w busybox sh -c 'sleep 3; exit 5'
d wait lp-w
d wait lp-w
d ps -a -f name=lp-w --format '{{.Names}} {{.Status}}'
d rm lp-w

echo "# create, then start"
d create --name lp-c busybox echo made
d ps -a -f name=lp-c --format '{{.Names}} {{.Status}}'
d inspect -f '{{.State.Status}} {{.State.ExitCode}} {{.State.StartedAt}} {{.State.FinishedAt}}' lp-c
d logs lp-c
d start lp-c
d wait lp-c
d logs lp-c
d start -a lp-c
d rm lp-c

echo "# environment variables"
d run --rm -e FOO=bar -e EMPTY= -e 'SP=a b "q" '\''s' busybox sh -c 'echo "$FOO|$EMPTY|$SP|$HOME"'
d run --rm -e HOME=/tmp busybox sh -c 'echo $HOME'
# One variable: the docker command sends several in any order.
d run --name lp-e -e 'A=1 two' busybox sh -c 'echo $A'
d inspect -f '{{.Config.Env}}' lp-e
d rm lp-e

echo "# stop: a command with a handler, and one without"
d run -d --name lp-t busybox sh -c 'trap "echo bye; exit 7" TERM; echo ready; while :; do sleep 1; done'
await lp-t ready
d stop lp-t
d logs lp-t
d inspect -f '{{.State.ExitCode}}' lp-t
d rm lp-t
d run -d --name lp-t busybox sh -c 'echo ready; sleep 600'
await lp-t ready
d stop -t 2 lp-t
d inspect -f '{{.State.ExitCode}}' lp-t
d rm lp-t

echo "# --name twice, --rm with -d"
d run -d --name lp-r busybox sleep 600
d run -d --name lp-r busybox sleep 600
d rm -f lp-r
d run -d --rm --name lp-r busybox sh -c 'echo short; sleep 2'
sleep 10
d ps -a -f name=lp-r --format '{{.Names}}'
d inspect lp-r

echo "# no such container"
d logs lp-nothere
d stop lp-nothere
d wait lp-nothere
d rm lp-nothere
d rm -f lp-nothere
d kill lp-nothere
d start lp-nothere
d inspect -f '{{.State.ExitCode}}' lp-nothere

if [ "${PORTS:-}" = 1 ]; then
	echo "# a published port"
	d run -d --name lp-p -p 127.0.0.1:18080:80 busybox sh -c 'mkdir -p /www; echo hello-web > /www/index.html; echo serving; exec httpd -f -p 80 -h /www'
	await lp-p serving
	tries=0
	until page=$(curl --silent --max-time 10 http://127.0.0.1:18080/); do
		tries=$((tries + 1))
		[ "$tries" -lt 60 ] || break
		sleep 1
	done
	echo "curl: $page"
	d port lp-p
	d port lp-p 80
	d ps -f name=lp-p --format '{{.Names}} {{.Ports}}'
	d inspect -f '{{json .NetworkSettings.Ports}}' lp-p
	d stop -t 2 lp-p
	d port lp-p
	d rm lp-p
fi
