#!/bin/sh
# One docker command: its arguments in a line, quoted for a shell, then its
# standard input. Its output goes back, and a byte 0 and the status behind it.
IFS= read -r line || exit 0
eval "docker $line" 2>&1
printf '\000%03d' $?
