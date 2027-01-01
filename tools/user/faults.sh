#!/bin/ash
# What the boot runs in busybox's ash to see that a program that fails
# ends alone: the shell says how it ended and goes on, and so does a
# process in the background. The lines it prints are among those
# tools/boot/expected-lines.txt asks for; the shell's own, such as
# "Segmentation fault", come on the error output.
sleep 2 &
beside=$!
for what in read write call; do
	/fault $what
	echo "faults: $what ended with $?"
done
echo "faults: in a pipe, $(/fault read | cat; echo and the shell goes on)"
( /fault write; exit 4 )
echo "faults: a subshell went on after one and exited with $?"
wait $beside
echo "faults: the process in the background exited with $?"
echo "faults: done"
