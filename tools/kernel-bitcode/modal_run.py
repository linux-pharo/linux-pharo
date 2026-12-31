# SPDX-License-Identifier: MIT
"""Run kernel-bitcode.sh on rented CPUs (https://modal.com) and bring its output back.

    python3 modal_run.py               # say what it would cost
    python3 modal_run.py --run OUTDIR  # do it

Needs the `modal` package and MODAL_TOKEN_ID / MODAL_TOKEN_SECRET in the environment.
The work itself is kernel-bitcode.sh; this file only provides a machine for it.
"""
import pathlib
import subprocess
import sys

import modal

CORES, MEMORY_MIB, TIMEOUT_S = 16, 16384, 45 * 60
USD_PER_CORE_HOUR, USD_PER_GIB_HOUR = 0.0473, 0.008
HERE = pathlib.Path(__file__).resolve().parent

image = (
    modal.Image.debian_slim(python_version="3.13")
    .apt_install("git", "make", "gcc", "libc6-dev", "flex", "bison", "bc", "zstd", "xz-utils",
                 "wget", "gnupg", "ca-certificates", "lsb-release", "libelf-dev", "libssl-dev", "perl", "cpio", "rsync")
    .run_commands("wget -qO /tmp/llvm.sh https://apt.llvm.org/llvm.sh", "bash /tmp/llvm.sh 21")
    .add_local_file(HERE / "kernel-bitcode.sh", "/work/kernel-bitcode.sh")
)
app = modal.App("linux-pharo-kernel-bitcode", image=image)


@app.function(cpu=CORES, memory=MEMORY_MIB, timeout=TIMEOUT_S)
def build() -> tuple[str, dict[str, bytes]]:
    done = subprocess.run(["sh", "/work/kernel-bitcode.sh", "--run", "/tmp/kernel"],
                          env={"PATH": "/usr/lib/llvm-21/bin:/usr/local/bin:/usr/bin:/bin", "HOME": "/root", "JOBS": str(CORES * 2)},
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    out = pathlib.Path("/tmp/kernel/out")
    names = ["kernel-bitcode.tar.zst", "build.log", "failed.txt", "bitcode-files.txt", "not-bitcode.txt"]
    return f"exit {done.returncode}\n{done.stdout[-4000:]}", {n: (out / n).read_bytes() for n in names if (out / n).exists()}


if __name__ == "__main__":
    ceiling = (CORES * USD_PER_CORE_HOUR + MEMORY_MIB / 1024 * USD_PER_GIB_HOUR) * TIMEOUT_S / 3600
    if len(sys.argv) != 3 or sys.argv[1] != "--run":
        print(f"{CORES} cores, {MEMORY_MIB // 1024} GiB, at most {TIMEOUT_S // 60} minutes: at most {ceiling:.2f} USD")
        sys.exit(0)
    target = pathlib.Path(sys.argv[2])
    target.mkdir(parents=True, exist_ok=True)
    with app.run():
        report, files = build.remote()
    print(report)
    for name, data in files.items():
        (target / name).write_bytes(data)
        print(f"{name}: {len(data)} bytes")
