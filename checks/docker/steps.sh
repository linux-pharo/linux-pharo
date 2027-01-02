#!/bin/sh
# The steps that compare.sh runs against two Docker daemons. For each command:
# the command, what it wrote to its standard output and error, and its exit
# status. Ids and times are replaced afterwards, by compare.sh.
#
#   DOCKER_HOST=... checks/docker/steps.sh
#
# DETACH_HOST is the DOCKER_HOST to detach at: over TCP the docker command (29)
# does not end when one detaches, whoever answers it.
# PORTS=1 adds the steps of a published port (a server with a network).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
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

# The same with the first argument as the standard input.
given() {
	printf '%s' "$1" > "$work/in"
	shift
	d "$@" < "$work/in"
}

# The same on a terminal, where the standard input of this function is typed
# as terminal.py says.
typed() {
	printf '$ docker'
	printf ' %s' "$@"
	printf '  (on a terminal)\n'
	timeout 300 python3 "$HERE/terminal.py" docker "$@"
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

docker rm -f lp-a lp-b lp-c lp-e lp-f lp-i lp-p lp-r lp-t lp-w lp-x lp-g lp-h > /dev/null 2>&1

echo "# run, in the foreground"
d run --rm busybox echo hello
d run --rm busybox sh -c 'exit 3'
d run --rm busybox sh -c 'echo one; echo two'
d run --rm busybox sh -c '[ $(date +%Y) -gt 2025 ] && echo now'
d run --rm busybox sh -c 'echo out; echo err >&2; exit 4'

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

echo "# standard error, apart from the output"
d run --name lp-a busybox sh -c 'echo one; sleep 1; echo two >&2; sleep 1; echo three'
d logs lp-a
d logs --tail 2 lp-a
d rm lp-a

echo "# standard input"
given 'two
lines
' run -i --rm busybox cat
given '' run -i --rm busybox cat
given 'not read' run --rm busybox cat
given "$(seq 20000)" run -i --rm busybox wc
given 'exit 6' run -i --rm busybox

echo "# a working directory"
d run --rm -w /some/where busybox pwd

echo "# a shell on a terminal"
typed run --rm -it busybox sh <<'STEPS'
expect / # 
type echo hi; tty; stty size; echo $TERM $HOME\r
expect /root\r\n/ # 
size 31 99
pause 2
size 30 100
pause 3
type stty size\r
expect 30 100\r\n/ # 
type sleep 100\r
expect sleep 100\r\n
pause 2
type \x03
expect / # 
type echo $?\r
expect 130\r\n/ # 
type nope\r
expect not found\r\n/ # 
type echo on\x08f\x08\x08done\r
expect / # 
type \x1b[A
expect done
type \r
expect / # 
type exit 3\r
STEPS

echo "# Ctrl-C, and the end of the input, for process 1"
# Nothing is typed before the docker command has the terminal for itself.
typed run --rm -it busybox sh -c 'echo ready; exec sleep 5' <<'STEPS'
expect ready
pause 1
type \x03
STEPS
typed run --rm -it busybox sh -c 'echo ready; exec cat' <<'STEPS'
expect ready\r\n
type abc\r
expect abc\r\nabc\r\n
type x\x7fy\r
expect y\r\ny\r\n
type \x04
STEPS

echo "# detach, and attach again"
DOCKER_HOST=${DETACH_HOST:-${DOCKER_HOST:-}} typed run -it --name lp-i busybox sh -c 'echo ready; exec cat' <<'STEPS'
expect ready\r\n
type one\r
expect one\r\none\r\n
type \x10\x11
STEPS
d ps -f name=lp-i --format '{{.Names}} {{.Status}}'
typed attach lp-i <<'STEPS'
pause 3
type two\r
expect two\r\ntwo\r\n
type \x04
STEPS
d wait lp-i
d logs lp-i
d rm lp-i

echo "# exec"
d run -d --name lp-x -e 'A=1 two' busybox sh -c 'echo ready; sleep 600'
await lp-x ready
d exec lp-x uname -s
d exec lp-x sh -c 'echo out; echo err >&2; exit 5'
given 'piped' exec -i lp-x cat
d exec -e B=3 lp-x sh -c 'echo "$A $B $HOME"'
d exec -w /tmp lp-x pwd
d exec -w /nowhere lp-x pwd
d exec lp-x nope
d exec lp-x /tmp
d exec lp-x sh -c 'echo left > /tmp/file'
d exec lp-x cat /tmp/file
d exec -t lp-x tty
typed exec -it lp-x sh <<'STEPS'
expect / # 
type test -t 0 && stty size; cat /tmp/file\r
expect left\r\n/ # 
type sleep 100\r
expect sleep 100\r\n
pause 2
type \x03
expect / # 
type exit 4\r
STEPS
d exec -d lp-x sh -c 'echo later > /tmp/detached'
sleep 3
d exec lp-x cat /tmp/detached
d logs lp-x
d exec lp-x kill -TERM 1
d ps -f name=lp-x --format '{{.Names}} {{.Status}}'
d kill lp-x
d exec lp-x true
d rm lp-x
d exec lp-x true

echo "# a command that cannot be started"
d run --name lp-a busybox nope
d ps -a -f name=lp-a --format '{{.Status}} {{.State}}'
d inspect -f '{{.State.Status}} {{.State.ExitCode}} {{.State.Error}}' lp-a
d logs lp-a
d start lp-a
d rm lp-a
d run --rm busybox /tmp
d run --rm --device /dev/nothing busybox true

echo "# users"
d run --rm -u nobody busybox sh -c 'id; echo $HOME'
d run --rm -u 1000:5 busybox sh -c 'id; echo $HOME'
d run --rm -u nosuch busybox id
d run -d --name lp-g -u daemon busybox sleep 600
d exec lp-g id
d exec -u root lp-g id
d exec -u nosuch lp-g id
d exec -u 0:nosuch lp-g id
d exec -d lp-g nope
d rm -f lp-g

echo "# directories and files of the host"
mkdir -p "$work/dir/below"
echo one > "$work/dir/file"
echo deep > "$work/dir/below/file"
d run --rm -v "$work/dir:/data" busybox sh -c 'cat /data/file /data/below/file; echo two > /data/new; echo more >> /data/new; mv /data/file /data/moved; ln -s new /data/link; cat /data/link; rm /data/below/file; ls /data'
(cd "$work/dir" && find . | sort && cat new moved)
d run --rm -v "$work/dir:/data:ro" busybox sh -c 'cat /data/moved; echo x > /data/new; echo $?'
d run --rm -v "$work/dir/moved:/etc/one" busybox cat /etc/one
d run --rm -v "$work/made:/data" busybox sh -c 'ls -A /data; echo $?'
ls -d "$work/made"
d run --rm --mount "type=bind,src=$work/nothing,dst=/data" busybox true
printf '#!/bin/sh\necho from a volume, in $PWD\n' > "$work/dir/script"
chmod 755 "$work/dir/script"
d run --rm -v "$work/dir:/data" -w /data busybox ./script
d run --rm -v "$work/dir:/data" busybox /data/moved
d run -d --name lp-h -v "$work/dir:/data" busybox sleep 600
echo changed > "$work/dir/moved"
d exec lp-h cat /data/moved
echo again > "$work/dir/moved"
d exec lp-h cat /data/moved
d rm -f lp-h

echo "# cp"
d run -d --name lp-g busybox sleep 600
mkdir -p "$work/tree/below"
echo first > "$work/tree/a"
seq 30000 > "$work/tree/below/numbers"
ln -s a "$work/tree/link"
d cp "$work/tree" lp-g:/tmp
d exec lp-g sh -c 'find /tmp | sort'
d exec lp-g sh -c 'cat /tmp/tree/link; wc -l /tmp/tree/below/numbers'
d cp "$work/tree/a" lp-g:/tmp/renamed
d exec lp-g cat /tmp/renamed
d cp lp-g:/tmp/tree "$work/back"
diff -r "$work/tree" "$work/back" && echo "the same came back"
d cp lp-g:/tmp/tree/link "$work/link"
readlink "$work/link"
d cp lp-g:/nowhere "$work/back"
d cp "$work/tree/a" lp-g:/nowhere/a
d cp "$work/tree/a" nosuch:/tmp
d rm -f lp-g

echo "# restart"
d run -d --name lp-g busybox sh -c 'echo hello; sleep 600'
await lp-g hello
d restart -t 0 lp-g
await lp-g hello 2
d logs lp-g
d ps -f name=lp-g --format '{{.Names}} {{.Status}}'
d restart nosuch

echo "# the filters of ps"
d run --name lp-h busybox sh -c 'exit 3'
d create --name lp-a busybox true
d ps -a -f name=lp- -f status=exited --format '{{.Names}}'
d ps -a -f name=lp- -f status=created -f status=running --format '{{.Names}}'
d ps -a -f name='^lp-[gh]$' --format '{{.Names}}'
d ps -a -f name=lp- -f exited=3 --format '{{.Names}}'
d ps -a -f name=lp- -f ancestor=busybox --format '{{.Names}}'
d ps -a -f name=lp- -f ancestor=other --format '{{.Names}}'
d ps -a -f name=lp- -f before=lp-h --format '{{.Names}}'
d ps -a -f name=lp- -f since=lp-h --format '{{.Names}}'
d ps -l --format '{{.Names}}'
d ps -n 2 --format '{{.Names}}'
d ps -f colour=red
d ps -f status=asleep

echo "# stats, and a limit of the memory"
d stats --no-stream --format '{{.Name}} {{.PIDs}}' lp-g
d stats --no-stream --format '{{.Name}} {{.PIDs}}' lp-h
d stats --no-stream nosuch
d rm -f lp-g lp-h lp-a
d run --name lp-g -m 64m busybox echo fits
d inspect -f '{{.HostConfig.Memory}}' lp-g
d rm lp-g
d run --rm -m 1m busybox true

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
