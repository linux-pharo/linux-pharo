#!/usr/bin/env python3
"""Make of a kernel that was built on this computer what the machine needs to
build it again: its sources, and the commands.

    commands.py KERNEL ROOT TARGET [OBJECT...]

KERNEL was built in its own directory, so that every name in its commands is
relative. ROOT receives linux/ (every file that a compiler read, and nothing
else), args/ (the options of each command, which cc1, as, ld and ar read from
there), and commands, for the /init of tools/tinycc. With OBJECTs only those
are compiled and nothing is linked.

The commands are the ones of the kernel's own build, as it recorded them
(.NAME.cmd); the compiler's driver says what it would run for each (-###).
What is left out: dependency files, and the programs that the build makes for
itself and runs (gen*, vdso2c, relocs, sorttable): the C files that those
write are in linux/ as they were written here.
"""
import os
import pathlib
import re
import shlex
import shutil
import subprocess
import sys

kernel, root, target = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2]).resolve(), sys.argv[3]
only = sys.argv[4:]
gcc = target + '-gcc'
commands, made, needed = [], set(), set()
for name in ('linux', 'args'):
    (root / name).mkdir(parents=True, exist_ok=True)


def arguments(name, words):
    """A file of options; each is quoted, because the reader drops backslashes and quotes."""
    path = root / 'args' / name
    path.write_text(''.join('"' + re.sub(r'(["\\])', r'\\\1', word) + '"\n' for word in words))
    return f'@/args/{name}'


def without(words, option, following=0):
    while option in words:
        at = words.index(option)
        del words[at:at + 1 + following]
    return words


def recorded():
    """The object files of the kernel: name -> (the command, the files it read)."""
    found = {}
    for path in sorted(kernel.rglob('.*.cmd')):
        text = path.read_text(errors='replace')
        line = re.search(r'^savedcmd_(\S+) := (.*)$', text, re.M)
        if not line or not line[2].startswith(gcc + ' ') or not line[1].endswith('.o'):
            continue
        # Commands after the compiler's own are checks that change nothing here.
        command = re.split(r' ; ', line[2].replace('$(pound)', '#').replace('$$', '$'))[0]
        read = re.search(r'^source_\S+ := (\S+)$', text, re.M)
        files = [read[1]] if read else []
        listed = re.search(r'^deps_\S+ := \\\n((?:.*\\\n)*.*\n)', text, re.M)
        for word in (listed[1] if listed else '').replace('\\\n', ' ').split():
            files.append(re.sub(r'^\$\(wildcard (.*)\)$', r'\1', word))
        found[line[1]] = command, [f for f in files if not f.startswith(('$', '/', 'include/config/')) and not f.endswith(')')]
    return found


def compile_(number, name, command):
    words = shlex.split(command)
    words = [w for w in words if not w.startswith('-Wp,-MMD')]
    told = subprocess.run([*words, '-###'], cwd=kernel, text=True, capture_output=True).stderr
    steps = [shlex.split(line) for line in told.splitlines() if line.startswith(' ')]
    for step in steps:
        tool, words = pathlib.Path(step[0]).name, step[1:]
        for at, word in enumerate(words):
            if re.match(r'/tmp/cc\w+\.s$', word):
                words[at] = '/tmp/a.s'
        if tool == 'cc1':
            without(words, '-iprefix', 1)
            commands.append(f'/bin/cc1 {arguments(f"{number}.cc1", words)}')
        elif tool == 'as' or tool == target + '-as':
            commands.append(f'/bin/as {arguments(f"{number}.as", words)}')
        else:
            sys.exit(f'{name}: what is {tool}?')
    made.add(name)


objects = recorded()
for number, (name, (command, files)) in enumerate(sorted(objects.items())):
    if only and name not in only:
        continue
    compile_(number, name, command)
    needed.update(files)
    # Files that the assembler reads.
    source = kernel / files[0]
    if source.suffix == '.S':
        for binary in re.findall(r'\.incbin\s+\\?"([^"\\]+)', source.read_text(errors='replace')):
            needed.add(binary)
if only:
    commands += [f'send /linux/{name}' for name in only]
else:
    link = (kernel / 'link.sh').read_text().split('\n')
    for number, line in enumerate(each for each in link if each.strip()):
        words = shlex.split(line)
        tool = words[0].removeprefix(target + '-')
        commands.append(f'/bin/{tool} {arguments(f"link{number}.{tool}", words[1:])}')
        needed.update(w for w in words[1:] if (kernel / w).is_file() and w not in objects and not w.endswith('.a') and not w.endswith('.inside'))
        needed.update(w.split('=', 1)[1] for w in words[1:] if w.startswith('--script='))
    commands += ['send /linux/vmlinux.inside', 'send /linux/shell.inside']

for name in sorted(needed):
    source, to = kernel / name, root / 'linux' / os.path.normpath(name)
    if not source.exists():
        continue
    to.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, to)
# A compiler looks through every directory it was told of, and writes next to the sources.
for name in made:
    (root / 'linux' / name).parent.mkdir(parents=True, exist_ok=True)
(root / 'tmp').mkdir(exist_ok=True)
(root / 'commands').write_text('cd /linux\n' + '\n'.join(commands) + '\n')
(root / 'objects').write_text('\n'.join(sorted(made)) + '\n')
print(f'{len(made)} objects, {len(commands)} commands, {len(needed)} files')
