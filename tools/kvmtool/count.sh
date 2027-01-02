#!/bin/sh
# Say what a program asked of KVM, from the output of strace -f:
#   count.sh LOG
# First the requests by name and number of times, then the capabilities it
# asked for with the answers, then the other calls that need support of the
# machine.
set -eu
echo "requests:"
grep -o -E 'ioctl\([0-9]+(<[^>]*>)?, KVM_[A-Z0-9_]+' "$1" | grep -o 'KVM_[A-Z0-9_]*' | sort | uniq -c | sort -rn
echo "capabilities:"
grep -o -E 'KVM_CHECK_EXTENSION, [^)]*\) += -?[0-9]+' "$1" | sed 's/KVM_CHECK_EXTENSION, //' | sort | uniq -c
echo "memory:"
grep -E 'mmap\(|mremap\(|memfd_create|shm' "$1" | grep -o -E 'mmap\([^,]*, [^)]*\)|mremap|memfd_create|shm[a-z]*' |
	sed -e 's/0x[0-9a-f]*/ADDR/' -e 's/, [0-9]*, PROT/, SIZE, PROT/' -e 's/, [0-9]*\(<[^>]*>\)*, \(0\|0x[0-9a-f]*\))/, FD, OFFSET)/' | sort | uniq -c | sort -rn
echo "calls:"
grep -o -E '(^|\] )[a-z_0-9]+\(' "$1" | sed 's/.*[] ]//' | tr -d '(' | sort | uniq -c | sort -rn
