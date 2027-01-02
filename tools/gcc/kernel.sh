#!/bin/sh
# Build a small current kernel for a PC with the compiler of build.sh on this
# computer, and make of it what the machine needs to build it again.
#
#   tools/gcc/kernel.sh ROOT [OBJECT...]
#
# ROOT receives the files for the machine's file system (commands.py); with
# OBJECTs only those are built there. The result of this computer stays in
# WORK/gcc/kernel: vmlinux.inside is what the machine has to make.
#
#   WORK  as for build.sh, whose steps fetch and outside have been run
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/../.." && pwd)
WORK=$(realpath "${WORK:-$TOP/work}")
OUT=$WORK/gcc
TARGET=x86_64-unknown-linux-gnu
PATH=$OUT/outside/bin:$PATH
export PATH
KERNEL=$OUT/kernel
root=$1
shift
if [ ! -e "$KERNEL/vmlinux.inside" ]; then
	rm -rf "$KERNEL"
	mkdir -p "$KERNEL"
	# Built in its own directory, so that no name in a command says where that is.
	(cd "$WORK/linux" && tar -cf - --exclude=.git --exclude=./Documentation --exclude=./drivers/gpu .) | tar -xf - -C "$KERNEL"
	mkdir -p "$KERNEL/Documentation" "$KERNEL/drivers/gpu"
	(cd "$WORK/linux" && find Documentation drivers/gpu -name 'Kconfig*' | tar -cf - -T -) | tar -xf - -C "$KERNEL"
	run() {
		make -C "$KERNEL" ARCH=i386 CROSS_COMPILE="$TARGET-" -j"${JOBS:-$(nproc)}" KBUILD_BUILD_USER=linux \
			KBUILD_BUILD_HOST=pharo KBUILD_BUILD_VERSION=1 KBUILD_BUILD_TIMESTAMP='Fri Jan 1 00:00:00 UTC 2027' "$@"
	}
	run tinyconfig > "$OUT/logs/kernel.log" 2>&1
	cat "$HERE/target.config" >> "$KERNEL/.config"
	run olddefconfig >> "$OUT/logs/kernel.log" 2>&1
	run vmlinux >> "$OUT/logs/kernel.log" 2>&1 || { tail -n 30 "$OUT/logs/kernel.log" >&2; exit 1; }
	# The link, without the kernel's script around it, which also runs programs
	# of the kernel's own on the result.
	(cd "$KERNEL" && python3 -I - > link.sh <<'PYTHON'
import re, shlex, subprocess
t = 'x86_64-unknown-linux-gnu-'
line = re.search(r'^savedcmd_\S+ := (.*)$', open('.vmlinux.unstripped.cmd').read(), re.M)[1]
words = shlex.split(line.split(';')[0])
flags = words[2].split() + words[3].split()
def members(archive):
    return subprocess.run([t + 'ar', 't', archive], check=True, text=True, capture_output=True).stdout.split()
libraries = ['lib/lib.a', 'arch/x86/lib/lib.a']
new = []
for archive in ['vmlinux.a'] + libraries:
    name = archive.replace('/', '-').removesuffix('.a') + '.inside.a'
    new.append(name)
    prefix = '' if archive == 'vmlinux.a' else archive[:archive.rindex('/') + 1]
    names = [m if m.startswith(prefix) else prefix + m for m in members(archive)]
    print(shlex.join([t + 'ar', 'cDPrsT', name] + names))
print(shlex.join([t + 'ld'] + flags + ['--script=arch/x86/kernel/vmlinux.lds', '-o', 'vmlinux.inside', '--whole-archive', new[0],
    '.vmlinux.export.o', 'init/version-timestamp.o', '--no-whole-archive', '--start-group'] + new[1:] + ['--end-group']))
PYTHON
	sh -e link.sh)
	# The first program for it, recorded the way the kernel's build records.
	cp "$HERE/shell.c" "$KERNEL/shell.c"
	(cd "$KERNEL" &&
		command="$TARGET-gcc -m32 -Os -Wall -static -fno-pic -fno-stack-protector -ffreestanding -nostdinc -Itools/include/nolibc -Iusr/include -c -o shell.o shell.c" &&
		run headers > "$OUT/logs/kernel-headers.log" 2>&1 &&
		$command &&
		{
			echo "savedcmd_shell.o := $command"
			echo "source_shell.o := shell.c"
			printf 'deps_shell.o := \\\n'
			${command% -c*} -M shell.c | sed 's/^[^:]*://' | tr -d '\\' | tr -s ' \n' '\n\n' | sed '/^$/d;s|.*|  & \\|'
			echo
		} > .shell.o.cmd &&
		echo "$TARGET-ld -m elf_i386 -static -o shell.inside shell.o" >> link.sh && tail -n 1 link.sh | sh -e)
fi
ls -l "$KERNEL/vmlinux.inside"
"$HERE/commands.py" "$KERNEL" "$root" "$TARGET" "$@"
