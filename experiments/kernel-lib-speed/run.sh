#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Time the calls of checks/kernel-lib on the translation and on WebAssembly builds of the same bitcode.
#
#   LLVM2PHARO=/path/to/llvm2pharo [ROUNDS=4] ./run.sh BUILD
#
# BUILD is what checks/kernel-lib/run.sh left there (all.bc, all.wasm, all.expected). Every round runs each of
# the three once, one after the other on the same machine: Pharo, V8's one-pass compiler with a compare before
# every access to memory, and V8 as it comes (the optimizing compiler for what runs often). Prints for every
# driver the least microseconds over all rounds, and what Pharo takes as a multiple of the two others.
set -eu
: "${LLVM2PHARO:?set LLVM2PHARO to a checkout of llvm2pharo}"
HERE=$(cd "$(dirname "$0")" && pwd)
build=$(cd "$1" && pwd)
export LLVM2PHARO_ROOT="$(cd "$LLVM2PHARO" && pwd)"
export LINUX_PHARO_SRC="$HERE/../../src"
export LLVM2PHARO_BITCODE="$build/all.bc" LLVM2PHARO_EXPECTED="$build/all.expected"
cases="$HERE/../../checks/kernel-lib/drivers.cases"
out="$build/times"; mkdir -p "$out"
for round in $(seq "${ROUNDS:-4}"); do
	"${PHARO_VM:-$LLVM2PHARO/build/vm/pharo}" --headless "${PHARO_IMAGE:-$LLVM2PHARO/build/image/Pharo.image}" \
		--no-default-preferences st "$LLVM2PHARO/scripts/load.st" "$HERE/../../checks/kernel-lib/load-machine.st" "$HERE/time.st" > "$out/pharo.$round"
	node --liftoff-only --wasm-enforce-bounds-checks "$HERE/time.mjs" "$build/all.wasm" "$cases" "$build/all.expected" > "$out/onepass.$round"
	node "$HERE/time.mjs" "$build/all.wasm" "$cases" "$build/all.expected" > "$out/v8.$round"
done
uname -m; grep -m1 'model name' /proc/cpuinfo || grep -m1 'CPU part' /proc/cpuinfo || true
echo "driver, least us: Pharo, one pass, V8 as it comes; Pharo / one pass, Pharo / V8"
for what in pharo onepass v8; do
	for file in "$out/$what".*; do tr '\r' '\n' < "$file" | sed -n "s/^us \([a-z_]*\) \([0-9]*\)$/$what \1 \2/p"; done
done | awk '
	$2 == "total" { next }
	{ key = $1 " " $2; if (!(key in least) || $3 < least[key]) least[key] = $3; if (!($2 in seen)) { seen[$2] = 1; order[++count] = $2 } }
	END {
		for (i = 1; i <= count; i++) {
			n = order[i]; p = least["pharo " n]; o = least["onepass " n]; v = least["v8 " n]
			printf "%-18s %8d %8d %8d %7.1f %7.1f\n", n, p, o, v, p / o, p / v
			P += p; O += o; V += v; logs += log(p / o)
		}
		printf "%-18s %8d %8d %8d %7.1f %7.1f\n", "total", P, O, V, P / O, P / V
		printf "geometric mean of Pharo / one pass: %.1f\n", exp(logs / count)
	}'
echo "the totals of each round"
for file in "$out"/*; do echo "$(basename "$file") $(tr '\r' '\n' < "$file" | grep '^us total')"; done
