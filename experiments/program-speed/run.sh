#!/bin/bash
# How fast programs of one thread are with two checkouts of this repository,
# each with the kernel, the translator and the C library that it names.
#
#   experiments/program-speed/run.sh BEFORE AFTER
#
# In both, `./build.sh fetch && ./build.sh build` must have run. The two are
# booted in turn, TURNS times each (default: 6), on a machine that does
# nothing else. Logs go to AFTER/work/program-speed. The table has the
# median of all rounds but the first three of every boot, and the same of
# the fastest round of each boot.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
before=$(realpath "$1") after=$(realpath "$2")
. "$after/versions.lock"
llvm=/usr/lib/llvm-$CLANG_VERSION
[ ! -d "$llvm/bin" ] || PATH=$llvm/bin:$PATH
if [ -z "${LLVM2PHARO_LIBLLVM:-}" ] && [ -e "$llvm/lib/libLLVM.so.$CLANG_VERSION.1" ]; then
	export LLVM2PHARO_LIBLLVM="$llvm/lib/libLLVM.so.$CLANG_VERSION.1"
fi
export LLVM="${LLVM:-1}"
out=$after/work/program-speed
mkdir -p "$out"
for side in before after; do
	tree=${!side}
	mine=$out/$side
	mkdir -p "$mine"
	"$tree/tools/user/musl.sh" "$tree/work/musl-pharo" "$mine/musl" > /dev/null
	"$tree/tools/user/busybox.sh" "$tree/work/busybox-src" "$mine/musl" "$mine/busybox" > "$mine/busybox.log" 2>&1
	clang --target=wasm32-unknown-unknown -Xclang -mlong-double-64 -fmath-errno -O2 -fno-strict-overflow \
		-fno-strict-aliasing -fno-delete-null-pointer-checks -emit-llvm -nostdinc -isystem "$mine/musl/include" \
		-c "$here/bench.c" -o "$mine/bench.o"
	"$tree/tools/user/link.py" -o "$mine/bench" --libc "$mine/musl/lib" "$mine/bench.o"
	cc -O1 -o "$mine/gen" "$tree/work/linux/scripts/gen_init_cpio.c"
	"$mine/gen" /dev/stdin > "$mine/cpio" <<-LIST
		dir /dev 0755 0 0
		nod /dev/console 0600 0 0 c 5 1
		nod /dev/null 0666 0 0 c 1 3
		file /init $mine/bench 0755 0 0
		file /busybox $mine/busybox/busybox 0755 0 0
	LIST
done
for turn in $(seq "${TURNS:-6}"); do
	for side in before after; do
		tree=${!side}
		LLVM2PHARO=$tree/work/llvm2pharo PHARO_VM=$tree/work/vm/pharo INITRD=$out/$side/cpio timeout 600 \
			"$tree/tools/boot/boot.sh" "$tree/work/build" console=pharo < /dev/null > "$out/$side-$turn.log" 2>&1 || true
	done
done
python3 - "$out" <<'P'
import pathlib, re, statistics, sys
times = {}
for side in ('before', 'after'):
    for log in sorted(pathlib.Path(sys.argv[1]).glob(side + '-*.log')):
        for name, turn, ms in re.findall(r'bench: (\S+) (\d+) ([\d.]+)', log.read_text(errors='replace')):
            if int(turn) >= 3:
                times.setdefault(name, {}).setdefault(side, {}).setdefault(log.name, []).append(float(ms))
print('| Part | before, ms | after, ms | after / before | of the fastest rounds |\n|---|---|---|---|---|')
for name, sides in times.items():
    middle = {s: statistics.median(ms for boot in sides[s].values() for ms in boot) for s in sides}
    least = {s: statistics.median(min(boot) for boot in sides[s].values()) for s in sides}
    print('| %s | %.2f | %.2f | %.3f | %.3f |' % (name, middle['before'], middle['after'],
                                                middle['after'] / middle['before'], least['after'] / least['before']))
P
