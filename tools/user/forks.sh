#!/bin/ash
# What the boot runs in busybox's ash, the shell that needs fork: every
# line here starts a child with fork. The kernel starts /bin/ash for this
# file because of its first line. The lines it prints are among those
# tools/boot/expected-lines.txt asks for.
echo "forks: hello from a script that /bin/ash runs"
value=parent
( value=child; echo "forks: a subshell has $value" )
echo "forks: and the shell still has $value"
echo "forks: a pipe counted $(ls / | grep -c '^bin$') bin"
echo "forks: $( (cd /; pwd) | cat ) is where a subshell behind a pipe went"
echo "forks: this is $(uname -s) on $(uname -m)"
( echo "forks: from a child of a child in the background" & )
sleep 1 &
first=$!
( exit 3 ) &
second=$!
wait $second
echo "forks: a background child exited with $?"
wait $first
echo "forks: the other one with $?"
count=0
i=0
while [ $i -lt 200 ]; do
	( exit 0 ) && count=$((count + 1))
	i=$((i + 1))
done
echo "forks: $count of 200 children exited with 0"
echo one two three | while read a b c; do echo "forks: read $c $b $a in a loop behind a pipe"; done
case word in *) echo "forks: a single star matched" ;; esac
echo "forks: done"
