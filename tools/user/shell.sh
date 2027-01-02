#!/bin/sh
# What the boot runs in the busybox shell: the kernel starts /bin/sh for
# this file because of its first line. The lines it prints are among
# those tools/boot/expected-lines.txt asks for.
echo "shell: hello from a script that /bin/sh runs"
mount -t proc proc /proc
ls /proc
echo "shell: a pipe found meminfo $(ls /proc | grep -c '^meminfo$') time"
echo "shell: this is $(uname -s) $(uname -r) on $(uname -m)"
case word in *) echo "shell: a single star matched" ;; esac
echo "shell: done"
