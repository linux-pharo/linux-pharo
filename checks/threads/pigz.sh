#!/bin/sh
# pigz (https://zlib.net/pigz/), which compresses with several threads, and
# zlib, both unchanged: what three threads write here is compared with what
# they write on the machine that builds.
#
#   checks/threads/pigz.sh      (settings: env.sh)
#
# Exit status: 0 when every line is the same.
set -eu
. "$(dirname "$0")/env.sh"
P=$OUT/pigz
mkdir -p "$P/inside" "$P/work"
fetch() { # NAME COMMIT
	[ "$(git -C "$P/$1" rev-parse HEAD 2>/dev/null)" != "$2" ] || return 0
	mkdir -p "$P/$1"
	git -C "$P/$1" init -q
	git -C "$P/$1" fetch -q --depth 1 "https://github.com/madler/$1.git" "$2"
	git -C "$P/$1" -c advice.detachedHead=false checkout -q FETCH_HEAD
}
fetch zlib 51b7f2abdade71cd9bb0e7a373ef2610ec6f9daf	# 1.3.1
fetch pigz fe4894f57739e3039a2ffc2a2a360d35e19bacbe	# 2.8
flags="-O2 -w -DNOZOPFLI -DHAVE_UNISTD_H -I$P/zlib"
sources="zlib/adler32 zlib/crc32 zlib/deflate zlib/inflate zlib/infback zlib/inffast zlib/inftrees zlib/trees zlib/zutil
	pigz/pigz pigz/yarn pigz/try"
objects=
for source in $sources; do
	object=$P/inside/$(basename "$source").o
	# The compiler's own headers after the library's, for <stdatomic.h>.
	clang $flags $INSIDE -isystem "$(clang -print-resource-dir)/include" -c "$P/$source.c" -o "$object"
	objects="$objects $object"
done
link_inside "$P/inside/pigz" $objects
cc $flags -o "$P/pigz-outside" $(printf "$P/%s.c " $sources) -lpthread -lm
clang -O2 $INSIDE '-DPIGZ="/pigz"' '-DDIRECTORY="/work"' -c "$HERE/drive-pigz.c" -o "$P/inside/drive.o"
link_inside "$P/inside/drive" "$P/inside/drive.o"
cc -O2 "-DPIGZ=\"$P/pigz-outside\"" "-DDIRECTORY=\"$P/work\"" -o "$P/drive" "$HERE/drive-pigz.c"

cat "$WORK/linux/kernel/fork.c" "$WORK/linux/kernel/signal.c" "$WORK/linux"/kernel/futex/*.c | head -c 400000 > "$P/input"
cp "$P/input" "$P/work/input"
"$P/drive" > "$P/outside-all.txt"
grep '^pigz: ' "$P/outside-all.txt" > "$P/outside.txt"
cat > "$P/list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
dir /work 0755 0 0
file /init $P/inside/drive 0755 0 0
file /pigz $P/inside/pigz 0755 0 0
file /work/input $P/input 0644 0 0
LIST
boot "$P/list" "$OUT/pigz-inside.log" 1500
tr -d '\r' < "$OUT/pigz-inside.log" | grep -a '^pigz: ' > "$P/inside.txt" || true
for side in "$P/outside-all.txt" "$OUT/pigz-inside.log"; do
	echo "$(basename "$side"): $(tr -d '\r' < "$side" | grep -a '^time: ' | tr '\n' ' ')"
done
cat "$P/inside.txt"
diff "$P/outside.txt" "$P/inside.txt"
echo "the same outside"
