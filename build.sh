#!/bin/sh
# Fetch, build and boot the whole system: the kernel for ARCH=pharo as LLVM
# bitcode, translated to Pharo methods and started inside a Pharo image.
#
#   ./build.sh [--local] [fetch|build|boot|all]      (default: all)
#
#   fetch   get what versions.lock names: the kernel fork, llvm2pharo, the
#           C library, mininet-pharo, gns3-pharo and busybox at their commits, the Pharo VM release,
#           the Pharo image
#   build   compile the kernel to vmlinux.bc (tools/boot/build.sh)
#   boot    build the C library (tools/user/musl.sh) and busybox
#           (tools/user/busybox.sh; twice, the second time with the
#           shell that needs fork), compile the small init and the
#           programs it runs and pack all of it into an initramfs
#           (tools/user/build.sh), translate the kernel, call start_kernel
#           with that initramfs (tools/boot/boot.sh), keep the console in
#           WORK/boot.log and check it for the lines listed in
#           tools/boot/expected-lines.txt
#
#   --local   do not fetch the sources: use the clones next to this
#             repository (../linux, ../llvm2pharo, ../musl-pharo,
#             ../mininet-pharo, ../gns3-pharo and ../busybox) as they are
#
#   WORK          where everything goes (default: ./work)
#   LINUX_SRC     with --local, the kernel checkout     (default: ../linux)
#   LLVM2PHARO    with --local, the llvm2pharo checkout (default: ../llvm2pharo)
#   MUSL_SRC      with --local, the C library checkout  (default: ../musl-pharo)
#   MININET_SRC   with --local, the mininet-pharo checkout
#                 (default: ../mininet-pharo)
#   GNS3_SRC      with --local, the gns3-pharo checkout (default: ../gns3-pharo)
#   BUSYBOX_SRC   with --local, the busybox source      (default: ../busybox)
#   PHARO_VM      a Pharo VM launcher to use instead of the release
#   INITRD        a cpio archive to boot with instead of the one built here
#   INPUT         a file whose bytes are typed on the kernel's console
#                 (default, with the initramfs built here: what /echo
#                 and the shell read, tools/user/typed.txt)
#   METHOD_FILES  when set to 1, boot in the run image instead of the image
#                 that translates: the kernel and every program of the
#                 initramfs are translated once and written to method
#                 files, Pharo's minimal image loads the kernel's
#                 (tools/boot/run-image.sh), and the boot (tools/boot/run.sh)
#                 has no translator, no FFI and no LLVM. The same lines
#                 are expected. The log is WORK/run-boot.log
#   KERNEL_FEATURES  build and boot a kernel with more turned on: "all", or
#                 names of experiments/kernel-features/fragments joined by
#                 "+" (default: none). It gets a directory of its own,
#                 WORK/build-KERNEL_FEATURES
#   BOOT_TIMEOUT  seconds after which the boot is stopped (default: 600)
#   JOBS          parallel jobs of the kernel's build (default: all CPUs)
#
# Runs on Linux, x86_64 and arm64. Nothing is installed: when a program is
# missing, the script names it and stops. Exit status: 0 when every expected
# line is in the boot log, 1 when one is missing, 2 for a usage error, 3 when
# something is missing or could not be fetched, 4 when the kernel did not
# build.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/versions.lock"

local=
step=all
for argument in "$@"; do
	case "$argument" in
		--local) local=1 ;;
		fetch | build | boot | all) step=$argument ;;
		*) sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p}' "$0" >&2; exit 2 ;;
	esac
done

WORK=${WORK:-$HERE/work}
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
if [ -n "$local" ]; then
	LINUX_SRC=${LINUX_SRC:-$HERE/../linux}
	LLVM2PHARO=${LLVM2PHARO:-$HERE/../llvm2pharo}
	MUSL_SRC=${MUSL_SRC:-$HERE/../musl-pharo}
	MININET_SRC=${MININET_SRC:-$HERE/../mininet-pharo}
	GNS3_SRC=${GNS3_SRC:-$HERE/../gns3-pharo}
	BUSYBOX_SRC=${BUSYBOX_SRC:-$HERE/../busybox}
else
	LINUX_SRC=$WORK/linux
	LLVM2PHARO=$WORK/llvm2pharo
	MUSL_SRC=$WORK/musl-pharo
	MININET_SRC=$WORK/mininet-pharo
	GNS3_SRC=$WORK/gns3-pharo
	BUSYBOX_SRC=$WORK/busybox-src
fi
BUILD=$WORK/build${KERNEL_FEATURES:+-$KERNEL_FEATURES}
PHARO_VM=${PHARO_VM:-$WORK/vm/pharo}
export LLVM2PHARO PHARO_VM

stop() { echo "build.sh: $*" >&2; exit 3; }

# Every program the chosen steps run, checked before anything starts.
need() {
	missing=
	for program in "$@"; do
		command -v "$program" >/dev/null 2>&1 || missing="$missing $program"
	done
	[ -z "$missing" ] || stop "missing:$missing"
}

# The kernel's make takes LLVM=-21 for clang-21, LLVM=1 for a plain clang.
find_clang() {
	if [ -d "/usr/lib/llvm-$CLANG_VERSION/bin" ]; then
		PATH="/usr/lib/llvm-$CLANG_VERSION/bin:$PATH"
	fi
	if [ -n "${LLVM:-}" ]; then
		return
	elif clang --version 2>/dev/null | grep -q "clang version $CLANG_VERSION\."; then
		LLVM=1
	elif command -v "clang-$CLANG_VERSION" >/dev/null 2>&1; then
		LLVM=-$CLANG_VERSION
	else
		stop "missing: clang $CLANG_VERSION (clang or clang-$CLANG_VERSION on PATH, with llvm-link and ld.lld)"
	fi
	export LLVM
}

# llvm2pharo reads bitcode through libLLVM's shared library.
find_libllvm() {
	[ -z "${LLVM2PHARO_LIBLLVM:-}" ] || return 0
	for library in "/usr/lib/llvm-$CLANG_VERSION/lib/libLLVM.so.$CLANG_VERSION.1" \
		"/usr/lib/llvm-$CLANG_VERSION/lib/libLLVM.so" \
		"/usr/lib64/libLLVM.so.$CLANG_VERSION.1" "/usr/lib/libLLVM.so.$CLANG_VERSION.1"; do
		if [ -e "$library" ]; then
			export LLVM2PHARO_LIBLLVM="$library"
			return
		fi
	done
	if ldconfig -p 2>/dev/null | grep -q "libLLVM.so.$CLANG_VERSION.1"; then
		export LLVM2PHARO_LIBLLVM="libLLVM.so.$CLANG_VERSION.1"
		return
	fi
	stop "missing: libLLVM $CLANG_VERSION as a shared library (set LLVM2PHARO_LIBLLVM to its path)"
}

# One commit and nothing below it: the kernel's history is several GB.
try_fetch_commit() {
	directory=$1 url=$2 commit=$3
	if [ "$(git -C "$directory" rev-parse HEAD 2>/dev/null)" = "$commit" ]; then
		return
	fi
	echo "fetching $url at $commit"
	mkdir -p "$directory"
	git -C "$directory" init -q
	git -C "$directory" fetch -q --depth 1 --no-tags "$url" "$commit" || return 1
	git -C "$directory" -c advice.detachedHead=false checkout -q FETCH_HEAD
}

fetch_commit() {
	try_fetch_commit "$@" || stop "could not fetch $3 from $2"
}

# busybox is used unchanged, so there is no fork of it: the commit of the
# release in a mirror of busybox's own repository, or else the release's
# archive from busybox.net, checked against the checksum recorded here.
fetch_busybox() {
	[ "$(cat "$BUSYBOX_SRC/.fetched" 2>/dev/null)" != "$BUSYBOX_REF" ] || return 0
	rm -rf "$BUSYBOX_SRC"
	if ! try_fetch_commit "$BUSYBOX_SRC" https://github.com/mirror/busybox.git "$BUSYBOX_REF"; then
		need bzip2
		archive=busybox-$BUSYBOX_VERSION.tar.bz2
		url=https://busybox.net/downloads/$archive
		echo "fetching $url instead"
		rm -rf "$BUSYBOX_SRC"
		mkdir -p "$BUSYBOX_SRC"
		curl --fail --silent --show-error --location -o "$WORK/$archive" "$url" || stop "could not fetch $url"
		echo "$BUSYBOX_SHA256  $WORK/$archive" | sha256sum --check --quiet || stop "$archive does not match its checksum"
		tar -xjf "$WORK/$archive" -C "$BUSYBOX_SRC" --strip-components 1 && rm "$WORK/$archive"
	fi
	echo "$BUSYBOX_REF" > "$BUSYBOX_SRC/.fetched"
}

fetch_vm() {
	[ ! -x "$WORK/vm/pharo" ] || [ "$(cat "$WORK/vm/release" 2>/dev/null)" != "$PHARO_VM_RELEASE" ] || return 0
	case "$(uname -m)" in
		x86_64) machine=x86_64 ;;
		aarch64 | arm64) machine=aarch64 ;;
		*) stop "no Pharo VM is published for $(uname -m) by this project" ;;
	esac
	archive=pharo-vm-linux-$machine.tar.gz
	url=https://github.com/linux-pharo/pharo-vm/releases/download/$PHARO_VM_RELEASE/$archive
	echo "fetching $url"
	rm -rf "$WORK/vm"
	mkdir -p "$WORK/vm"
	curl --fail --silent --show-error --location -o "$WORK/vm/$archive" "$url" || stop "could not fetch $url"
	curl --fail --silent --show-error --location -o "$WORK/vm/$archive.sha256" "$url.sha256" || stop "could not fetch $url.sha256"
	(cd "$WORK/vm" && sha256sum --check --quiet "$archive.sha256" && tar -xzf "$archive" && rm "$archive" "$archive.sha256") ||
		stop "the VM archive does not match its checksum"
	if [ ! -x "$WORK/vm/pharo" ]; then
		launcher=$(find "$WORK/vm" -type f -name pharo -perm -u+x | head -1)
		[ -n "$launcher" ] || stop "no pharo launcher in $archive"
		ln -s "${launcher#"$WORK/vm/"}" "$WORK/vm/pharo"
	fi
	echo "$PHARO_VM_RELEASE" > "$WORK/vm/release"
}

fetch() {
	need git curl tar unzip sha256sum
	if [ -z "$local" ]; then
		fetch_commit "$LINUX_SRC" https://github.com/linux-pharo/linux.git "$LINUX_REF"
		fetch_commit "$LLVM2PHARO" https://github.com/linux-pharo/llvm2pharo.git "$LLVM2PHARO_REF"
		fetch_commit "$MUSL_SRC" https://github.com/linux-pharo/musl-pharo.git "$MUSL_REF"
		fetch_commit "$MININET_SRC" https://github.com/linux-pharo/mininet-pharo.git "$MININET_REF"
		fetch_commit "$GNS3_SRC" https://github.com/linux-pharo/gns3-pharo.git "$GNS3_REF"
		fetch_busybox
	fi
	[ -d "$LINUX_SRC/arch/pharo" ] || stop "no kernel with arch/pharo in $LINUX_SRC"
	[ -e "$LLVM2PHARO/scripts/load.st" ] || stop "no llvm2pharo in $LLVM2PHARO"
	[ -d "$MUSL_SRC/arch/pharo" ] || stop "no musl with arch/pharo in $MUSL_SRC"
	[ -d "$MININET_SRC/src/VirtualSwitch" ] || stop "no mininet-pharo in $MININET_SRC"
	[ -d "$GNS3_SRC/src/NetworkLab" ] || stop "no gns3-pharo in $GNS3_SRC"
	[ -e "$BUSYBOX_SRC/shell/hush.c" ] || stop "no busybox in $BUSYBOX_SRC"
	[ "$PHARO_VM" != "$WORK/vm/pharo" ] || fetch_vm
	# The image is the one llvm2pharo pins for itself (scripts/pharo-version).
	[ -e "$LLVM2PHARO/build/image/Pharo.image" ] || "$LLVM2PHARO/scripts/get-image.sh" || stop "could not fetch the Pharo image"
}

build() {
	need make gcc flex bison bc
	find_clang
	need llvm-link ld.lld
	[ -d "$LINUX_SRC/arch/pharo" ] || stop "no kernel in $LINUX_SRC: run '$0 fetch' first"
	echo "building the kernel with clang $CLANG_VERSION; the output is in $WORK/build.log"
	fragments=
	case "${KERNEL_FEATURES:-}" in
		'') ;;
		all) fragments=$(echo "$HERE"/experiments/kernel-features/fragments/*.config) ;;
		*) for name in $(echo "$KERNEL_FEATURES" | tr '+' ' '); do
			fragment=$HERE/experiments/kernel-features/fragments/$name.config
			[ -e "$fragment" ] || stop "no such kernel feature: $name"
			fragments="$fragments $fragment"
		done ;;
	esac
	started=$(date +%s)
	if ! FRAGMENTS=$fragments "$HERE/tools/boot/build.sh" "$LINUX_SRC" "$BUILD" > "$WORK/build.log" 2>&1; then
		echo "the kernel did not build:" >&2
		grep -e 'error' -e '\*\*\*' "$WORK/build.log" | head -20 >&2
		exit 4
	fi
	echo "built vmlinux.bc in $(( $(date +%s) - started )) s"
}

# A program of LLVM under the name the kernel's make would use for it.
llvm_tool() {
	case "$LLVM" in
		1) echo "$1" ;;
		-*) echo "$1$LLVM" ;;
		*) echo "$LLVM$1" ;;
	esac
}

# The root file system the kernel unpacks: /dev/console, /init (the small
# init without a C library), the programs with the C library, and busybox
# with a script for its shell. /tests, which the small init becomes, runs
# them one after the other.
make_initrd() {
	[ -z "${INITRD:-}" ] || return 0
	need gcc make python3
	find_clang
	need "$(llvm_tool llvm-ar)" "$(llvm_tool llvm-ranlib)" "$(llvm_tool llvm-nm)" "$(llvm_tool opt)" "$(llvm_tool llvm-link)"
	[ -e "$LINUX_SRC/scripts/gen_init_cpio.c" ] || stop "no kernel in $LINUX_SRC: run '$0 fetch' first"
	[ -d "$MUSL_SRC/arch/pharo" ] || stop "no C library in $MUSL_SRC: run '$0 fetch' first"
	[ -e "$BUSYBOX_SRC/shell/hush.c" ] || stop "no busybox in $BUSYBOX_SRC: run '$0 fetch' first"
	echo "building the C library; the output is in $WORK/libc/build/make.log"
	started=$(date +%s)
	CLANG=$(llvm_tool clang) LLVM_AR=$(llvm_tool llvm-ar) LLVM_RANLIB=$(llvm_tool llvm-ranlib) \
		"$HERE/tools/user/musl.sh" "$MUSL_SRC" "$WORK/libc" > /dev/null || stop "the C library did not build"
	echo "built libc.a in $(( $(date +%s) - started )) s"
	echo "building busybox; the output is in $WORK/busybox/make.log"
	started=$(date +%s)
	CLANG=$(llvm_tool clang) HOSTCC=gcc LLVM_AR=$(llvm_tool llvm-ar) LLVM_LINK=$(llvm_tool llvm-link) \
		"$HERE/tools/user/busybox.sh" "$BUSYBOX_SRC" "$WORK/libc" "$WORK/busybox" > /dev/null || stop "busybox did not build"
	CONFIG=$HERE/tools/user/busybox-fork.config \
		CLANG=$(llvm_tool clang) HOSTCC=gcc LLVM_AR=$(llvm_tool llvm-ar) LLVM_LINK=$(llvm_tool llvm-link) \
		"$HERE/tools/user/busybox.sh" "$BUSYBOX_SRC" "$WORK/libc" "$WORK/busybox-fork" > /dev/null ||
		stop "the busybox with ash did not build"
	echo "built busybox, and a second one with ash, in $(( $(date +%s) - started )) s"
	user=$WORK/user${METHOD_FILES:+-method-files}
	CLANG=$(llvm_tool clang) HOSTCC=gcc LINUX=$LINUX_SRC MUSL=$WORK/libc BUSYBOX=$WORK/busybox \
		BUSYBOX_FORK=$WORK/busybox-fork METHOD_FILES=${METHOD_FILES:-} \
		"$HERE/tools/user/build.sh" "$user" > /dev/null ||
		stop "the programs of the initramfs did not build"
	INITRD=$user/initramfs.cpio
	# Typed ahead, so that the run needs nobody at the keyboard.
	INPUT=${INPUT:-$HERE/tools/user/typed.txt}
}

boot() {
	need timeout
	find_libllvm
	[ -e "$BUILD/vmlinux.bc" ] || stop "no kernel in $BUILD: run '$0 build' first"
	[ -x "$PHARO_VM" ] || stop "no Pharo VM at $PHARO_VM: run '$0 fetch' first"
	make_initrd
	export INITRD
	[ -z "${INPUT:-}" ] || export INPUT
	# The boot's own exit status is not judged: until the
	# kernel boots to the end it stops with an error at some point, and
	# what counts is how far it got.
	log=$WORK/boot.log
	if [ "${METHOD_FILES:-}" = 1 ]; then
		log=$WORK/run-boot.log
		echo "making the run image; the output is in $WORK/run-image.log"
		"$HERE/tools/boot/run-image.sh" "$BUILD" "$WORK/run/vmlinux.image" > "$WORK/run-image.log" 2>&1 ||
			stop "the run image could not be made"
		timeout "${BOOT_TIMEOUT:-600}" "$HERE/tools/boot/run.sh" "$WORK/run/vmlinux.image" 2>&1 | tee "$log" || true
	else
		timeout "${BOOT_TIMEOUT:-600}" "$HERE/tools/boot/boot.sh" "$BUILD" 2>&1 | tee "$log" || true
	fi
	echo
	failed=0
	while IFS= read -r line; do
		case "$line" in '' | '#'*) continue ;; esac
		if grep -q -F -e "$line" "$log"; then
			echo "found:   $line"
		else
			echo "MISSING: $line"
			failed=1
		fi
	done < "$HERE/tools/boot/expected-lines.txt"
	echo "the boot log is $log"
	return $failed
}

case "$step" in
	fetch) fetch ;;
	build) build ;;
	boot) boot ;;
	all) fetch; build; boot ;;
esac
