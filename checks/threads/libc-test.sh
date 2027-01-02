#!/bin/sh
# The tests of libc-test (https://wiki.musl-libc.org/libc-test.html) for
# threads, semaphores, thread-local variables, and what they stand on
# (setjmp, vfork, posix_spawn, popen), here and on the machine that builds,
# there linked with that system's musl (musl-gcc).
#
#   checks/threads/libc-test.sh      (settings: env.sh)
#
# Exit status: 0 when every test outside of libc-test.not-yet passed inside.
set -eu
. "$(dirname "$0")/env.sh"
commit=ec48b04fdfb31167e16449104a6b7a78728b6d56
L=$OUT/libc-test
if [ "$(git -C "$L" rev-parse HEAD 2>/dev/null)" != $commit ]; then
	mkdir -p "$L"
	git -C "$L" init -q
	git -C "$L" fetch -q --depth 1 https://repo.or.cz/libc-test.git $commit
	git -C "$L" -c advice.detachedHead=false checkout -q FETCH_HEAD
fi
[ -e "$OUT/busybox/busybox" ] ||
	"$ROOT/tools/user/busybox.sh" "$WORK/busybox-src" "$MUSL" "$OUT/busybox" > "$OUT/busybox.log" 2>&1

mkdir -p "$L/inside" "$L/outside"
: > "$L/src/common/options.h"
flags="-std=c99 -D_POSIX_C_SOURCE=200809L -fno-builtin -O1 -w -I$L/src/common"
compile() { # NAME FILE
	# The lists are split at their spaces.
	clang $flags $INSIDE -c "$2" -o "$L/inside/$1.o"
	musl-gcc $flags -c "$2" -o "$L/outside/$1.o"
}
link() { # NAME OBJECT...
	name=$1
	shift
	link_inside "$L/inside/$name" $(printf "$L/inside/%s.o " "$@")
	musl-gcc -static -o "$L/outside/$name" $(printf "$L/outside/%s.o " "$@")
}
common=
for file in print rand setrlim vmfill fdfill memfill path utf8; do
	compile common-$file "$L/src/common/$file.c"
	common="$common common-$file"
done
compile runtest "$L/src/common/runtest.c"
link runtest runtest $common
names=
quoted=
for file in "$L"/src/functional/pthread*.c "$L"/src/functional/sem_*.c "$L"/src/functional/ipc_sem.c \
	"$L"/src/functional/tls_align.c "$L"/src/functional/tls_init.c "$L"/src/functional/tls_local_exec.c \
	"$L"/src/functional/popen.c "$L"/src/functional/setjmp.c "$L"/src/functional/spawn.c "$L"/src/functional/vfork.c \
	"$L"/src/regression/pthread*.c "$L"/src/regression/sem_*.c "$L"/src/regression/raise-race.c; do
	name=$(basename "$file" .c)
	# This one takes all the memory there is. A process here has no limit.
	[ "$name" != pthread_create-oom ] || continue
	compile "$name" "$file"
	more=
	if [ "$name" = tls_align ]; then
		compile tls_align_dso "$L/src/functional/tls_align_dso.c"
		more=tls_align_dso
	fi
	link "$name" "$name" $more $common
	names="$names $name"
	quoted="$quoted\"$name\","
done
clang $flags $INSIDE "-DNAMES=$quoted" '-DDIRECTORY="/tests"' -c "$HERE/suite.c" -o "$L/inside/suite.o"
musl-gcc $flags "-DNAMES=$quoted" "-DDIRECTORY=\"$L/outside\"" -c "$HERE/suite.c" -o "$L/outside/suite.o"
link suite suite

"$L/outside/suite" > "$OUT/libc-test-outside.log" 2>&1
{
	for directory in /dev /dev/shm /tmp /bin /tests; do echo "dir $directory 0755 0 0"; done
	echo "nod /dev/console 0600 0 0 c 5 1"
	echo "nod /dev/null 0666 0 0 c 1 3"
	echo "file /bin/busybox $OUT/busybox/busybox 0755 0 0"
	for command in sh echo cat; do echo "slink /bin/$command /bin/busybox 0777 0 0"; done
	echo "file /init $L/inside/suite 0755 0 0"
	for name in runtest $names; do echo "file /tests/$name $L/inside/$name 0755 0 0"; done
} > "$OUT/libc-test.list"
boot "$OUT/libc-test.list" "$OUT/libc-test-inside.log" 1500

wrong=0
results() { tr -d '\r' < "$OUT/libc-test-$1.log" | grep -a -x -e "PASS $2" -e "FAIL $2" | cut -c1-4 || true; }
printf '%-34s %-8s %s\n' test outside inside
for name in $names; do
	inside=$(results inside "$name")
	note=
	if [ "$inside" != PASS ]; then
		note=$(sed -n "s/^$name  *//p" "$HERE/libc-test.not-yet")
		[ -n "$note" ] || { note="not expected"; wrong=1; }
	fi
	printf '%-34s %-8s %-8s %s\n' "$name" "$(results outside "$name")" "${inside:-none}" "$note"
done
exit $wrong
