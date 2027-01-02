#!/usr/bin/env python3
"""Run a command on a terminal of 24 rows and 80 columns, type on it, and
print all that it showed, one line of Python for each line, and how it ended.

    terminal.py COMMAND [ARGUMENT...] < STEPS

Each line of STEPS is one of

    expect TEXT     wait until TEXT has been shown after the last one expected
    type TEXT       type it
    pause SECONDS   for what shows nothing when it is ready
    size ROWS COLUMNS   change the size of the terminal

with the escapes of a Python string in TEXT. At the end of STEPS the command
gets 60 seconds to end. A shell draws its prompt again each time that the size
changes, and how often the docker command says so differs from run to run: that
is left out of what is printed. Exit status: that of the command, or 124 when it did
not end or did not show what was expected.
"""
import fcntl
import os
import pty
import re
import select
import struct
import sys
import termios
import time

shown = b""
looked = 0


def resize(rows, columns):
    fcntl.ioctl(terminal, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))


def read_until(done, seconds):
    """Read until done() or the end of the terminal; answer whether done()."""
    global shown
    end = time.monotonic() + seconds
    while not done():
        ready, _, _ = select.select([terminal], [], [], max(0, end - time.monotonic()))
        if not ready:
            return False
        try:
            data = os.read(terminal, 65536)
        except OSError:
            return False
        if not data:
            return False
        shown += data
    return True


def finish(status):
    drawn = re.sub(rb"(\r/ # \x1b\[J)+", b"", shown)
    for line in drawn.decode(errors="replace").splitlines(keepends=True):
        print("  |", repr(line)[1:-1])
    print("  =", status)
    sys.exit(status)


child, terminal = pty.fork()
if child == 0:
    # The parent sets the size of the terminal first.
    time.sleep(0.2)
    os.execvp(sys.argv[1], sys.argv[1:])
resize(24, 80)
for step in sys.stdin:
    word, _, text = step.rstrip("\n").partition(" ")
    data = text.encode().decode("unicode_escape").encode("latin-1")
    if word == "expect":
        if not read_until(lambda: data in shown[looked:], 120):
            print("  never shown:", repr(data))
            os.kill(child, 9)
            finish(124)
        looked = shown.index(data, looked) + len(data)
    elif word == "type":
        os.write(terminal, data)
    elif word == "pause":
        read_until(lambda: False, float(text))
    elif word == "size":
        resize(*map(int, text.split()))
    else:
        sys.exit("terminal.py: no step is called " + word)
read_until(lambda: False, 60)
for _ in range(50):
    ended, status = os.waitpid(child, os.WNOHANG)
    if ended:
        finish(os.waitstatus_to_exitcode(status) & 255)
    time.sleep(0.1)
os.kill(child, 9)
print("  did not end")
finish(124)
