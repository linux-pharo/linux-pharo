#!/usr/bin/env python3
"""Use the computer as a person would: switch it on, log in, write, restart,
look again, reach the Internet and be reached, switch it off.

    checks/computer/check.py

Starts tools/computer/power-on.sh on a terminal of its own and types. The disk
has to be a new one (WORK/computer/disk.img does not exist, or BUILD_ONLY=1
has just made it). Everything that appears is written to WORK/computer/check.log.
Exit status: 0 when every question got its answer.

    FETCH   an address to fetch and its SHA-256, separated by a space
            (default: a release of GNU sed at Debian's archive)
    GUEST   a disk with /boot and /bzImage (guest-disk.sh): a Linux that has
            to start on the real processor by way of /dev/kvm (default: none)
"""
import fcntl
import hashlib
import os
import pty
import re
import select
import subprocess
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.abspath(os.environ.get("WORK", os.path.join(ROOT, "work")))
DISK = os.path.join(WORK, "computer/disk.img")
URL = "http://archive.debian.org/debian/pool/main/s/sed/sed_4.4.orig.tar.xz"
PORT = os.environ.get("PORT", "18081")


class Computer:
    def __init__(self, log, *arguments, **environment):
        self.log = open(log, "ab", buffering=0)
        self.seen = b""
        pid, self.terminal = pty.fork()
        if pid == 0:
            os.environ.update(environment)
            os.execv(os.path.join(ROOT, "tools/computer/power-on.sh"), ["power-on.sh", *arguments])
        self.pid = pid

    def read(self, limit):
        if not select.select([self.terminal], [], [], limit)[0]:
            return False
        try:
            data = os.read(self.terminal, 65536)
        except OSError:
            data = b""
        if not data:
            raise EOFError("the computer is off")
        self.log.write(data)
        self.seen += data
        return True

    def wait(self, pattern, limit=60):
        """Until pattern has appeared; answer what came before it, and the match."""
        end = time.time() + limit
        while not (match := re.search(pattern, self.seen)):
            if time.time() > end or not self.read(max(0.1, end - time.time())):
                if time.time() > end:
                    raise TimeoutError(f"{pattern!r} did not appear in {limit} s; the end: {self.seen[-600:]!r}")
        before, self.seen = self.seen[:match.start()], self.seen[match.end():]
        return before, match

    def type(self, text):
        os.write(self.terminal, text.encode())

    def login(self, limit=90):
        start = time.time()
        self.wait(rb"login: ", limit)
        seconds = time.time() - start
        self.type("root\n")
        self.wait(rb"# ")
        return seconds

    def run(self, command, limit=60):
        """What the command prints, and its status. The marks are written in two parts, so that
        their echo is not taken for them."""
        self.type(f"echo 'beg''in'; {command}; echo 'en''d' $?\n")
        self.wait(rb"(?m)^begin\r*\n", limit)
        before, match = self.wait(rb"(?m)^end (\d+)\r*$", limit)
        self.wait(rb"# ")
        return before.decode(errors="replace").replace("\r", "").rstrip("\n"), int(match[1])

    def off(self, limit=60):
        end = time.time() + limit
        try:
            while time.time() < end:
                self.read(1)
        except EOFError:
            return os.waitstatus_to_exitcode(os.waitpid(self.pid, 0)[1])
        raise TimeoutError("the computer does not go off")

    def cut_the_power(self):
        """The whole group: the script, and the image with the machine in it."""
        os.killpg(self.pid, 9)
        os.waitpid(self.pid, 0)
        os.close(self.terminal)
        # The image takes a moment to go, and holds the disk until then.
        with open(DISK, "rb") as disk:
            fcntl.flock(disk, fcntl.LOCK_EX)


failed = []


def check(name, good, seen=""):
    print(("ok      " if good else "FAILED  ") + name + ("" if good else f": {seen}"), flush=True)
    good or failed.append(name)


def main():
    if "FETCH" in os.environ:
        url, digest = os.environ["FETCH"].split()
    else:
        url, digest = URL, hashlib.sha256(urllib.request.urlopen(URL, timeout=60).read()).hexdigest()
    log = os.path.join(WORK, "computer/check.log")
    if os.path.exists(log):
        os.unlink(log)

    computer = Computer(log, FORWARD=f"{PORT}:80")
    print(f"        login: after {computer.login(1800):.1f} s")
    text, _ = computer.run("tty; id -u; hostname; uname -m; grep ' / ' /proc/mounts | tail -n 1")
    check("root on the disk, on a terminal", text.split("\n")[:4] == ["/dev/ttyPharo0", "0", "pharo", "pharo"]
          and " / ext4 rw" in text, text)
    text, _ = computer.run("cat /proc/cpuinfo /sys/devices/soc0/machine /sys/devices/soc0/revision")
    check("it says what it is", text.count("Pharo virtual machine") == 2, text)
    text, _ = computer.run("date -u +%s; cat /sys/class/rtc/rtc0/since_epoch")
    check("the date is today's", all(abs(int(each) - time.time()) < 30 for each in text.split()), text)
    there = os.access("/dev/kvm", os.R_OK | os.W_OK)
    _, status = computer.run("test -c /dev/kvm")
    check(f"/dev/kvm is {'there' if there else 'not there'}, as outside", (status == 0) == there)
    text, _ = computer.run(f"wget -q -T 30 -O /root/fetched {url} && sha256sum /root/fetched", 120)
    check("a file from the Internet", digest in text, text)
    computer.run("mkdir -p /www; echo hello from the computer > /www/index.html; httpd -p 80 -h /www")
    page = subprocess.run(["curl", "-s", "--max-time", "30", f"http://127.0.0.1:{PORT}/"], capture_output=True, text=True).stdout
    check("a page to the outside", page == "hello from the computer\n", page)
    text, status = computer.run("adduser -D -s /bin/sh someone; echo written before the restart > ~someone/note; chown someone ~someone/note && echo x > /tmp/gone")
    check("a new user", (text, status) == ("", 0), text)

    computer.type("reboot\n")
    print(f"        login: again after {computer.login():.1f} s")
    text, _ = computer.run("cat ~someone/note; sha256sum /root/fetched; ls /tmp; dmesg | grep -c recovery")
    check("what was written is there, and nothing had to be repaired",
          "written before the restart" in text and digest in text and text.endswith("\n0") and "gone" not in text, text)
    text, _ = computer.run("su someone -c 'id -un; id -u; cat ~someone/note; cat /etc/shadow'")
    check("another user, who may not read everything", text.startswith("someone\n1000\nwritten") and "denied" in text, text)
    text, _ = computer.run(f"wget -q -T 30 -O - {url} | sha256sum", 120)
    check("the network is there again", digest in text, text)
    computer.type("poweroff\n")
    status = computer.off()
    check("poweroff ends Pharo with success", status == 0, status)
    sound = subprocess.run(["e2fsck", "-fn", DISK], capture_output=True, text=True, env={**os.environ, "PATH": os.environ["PATH"] + ":/usr/sbin:/sbin"})
    check("the disk is sound", sound.returncode == 0, sound.stdout)

    computer = Computer(log, MORE_DISKS=os.environ.get("GUEST", ""))
    computer.login()
    if os.environ.get("GUEST"):
        text, status = computer.run("mount -o ro /dev/pdb /mnt && /mnt/boot /mnt/bzImage 32", 120)
        check("a guest's Linux on the real processor", status == 0 and "guest: Linux x86_64" in text, text)
    computer.run("echo flushed > /root/flushed; sync")
    computer.type("while true; do echo $((n += 1)) > /root/n; done\n")
    time.sleep(3)
    computer.cut_the_power()
    computer = Computer(log)
    computer.login()
    text, _ = computer.run("cat /root/flushed; dmesg | grep -c 'recovery complete'")
    check("after a power failure the disk is repaired at the start", text == "flushed\n1", text)
    computer.type("halt\n")
    status = computer.off()
    check("halt ends Pharo with success", status == 0, status)
    print(f"{len(failed)} failed")
    return bool(failed)


sys.exit(main())
