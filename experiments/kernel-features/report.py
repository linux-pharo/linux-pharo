#!/usr/bin/env python3
"""Read what run.sh left behind and make tables of it.

    report.py --collect WORK/NAME    read the logs of one kernel, write its result.json
    report.py WORK...                the results below each WORK as Markdown tables
"""
import json
import pathlib
import re
import sys


def text(path):
    return path.read_text(errors='replace') if path.exists() else ''


def number(path):
    found = text(path).split()
    return int(found[0]) if found else None


def undefined(out):
    """Variables and functions that neither the module nor its table of sections defines,
    without the services of the host and LLVM's intrinsics; and assembler at file level."""
    given = set(re.findall(r'^(?:sym|alias)\s+(\S+)', text(out / 'vmlinux.sections'), re.M))
    lines = text(out / 'undefined.ll').splitlines()
    variables = [m.group(1) for m in (re.match(r'@"?([^" ]+)"? = external ', line) for line in lines) if m]
    functions = [m.group(1) for m in (re.match(r'declare .*?@"?([\w.$]+)"?\(', line) for line in lines) if m]
    return (sorted(set(variables) - given),
            sorted(name for name in functions if not name.startswith(('llvm.', 'pharo_host_'))),
            [line for line in lines if line.startswith('module asm')])


def collect(out):
    build, console = text(out / 'build.log'), text(out / 'boot.log')
    result = {'name': out.name, 'build_seconds': number(out / 'build.seconds'),
              'bitcode_bytes': number(out / 'bitcode.bytes'),
              'not_taken': text(out / 'not-taken.txt').split(),
              'warnings': sorted({line.split('warning:', 1)[1].strip() for line in build.splitlines()
                                  if 'warning:' in line and 'llvm-link' not in line}),
              'warning_count': build.count('warning:'),
              'errors': sorted({line.strip()[:200] for line in build.splitlines()
                                if re.search(r'(error:|undefined reference|symbol multiply defined)', line)}),
              'failed_objects': sorted(set(re.findall(r'\*\*\* \[[^\]]*?: (\S+?)\] Error', build)))}
    result['undefined_variables'], result['undefined_functions'], result['module_asm'] = undefined(out)
    for line in text(out / 'image.bytes').splitlines():
        name, size = line.rsplit(' ', 1)
        result[pathlib.Path(name).suffix[1:] + '_bytes'] = int(size)

    lines = []
    for line in console.splitlines():
        stamped = re.match(r'\s*([\d.]+) (.*)', line)
        if stamped:
            lines.append((float(stamped.group(1)), stamped.group(2)))
    summary = re.search(r'(\d+) functions translated in (\d+) s; (?:(\d+) stop at an instruction\D*)?(\d+) could not be',
                        console)
    if summary:
        result.update(functions=int(summary.group(1)), translate_seconds=int(summary.group(2)),
                      partly=int(summary.group(3) or 0), stubbed=int(summary.group(4)))
    result['partly_names'] = re.findall(r'\[pharo\]   stops at an instruction: (.*)', console)
    result['stubbed_names'] = re.findall(r'\[pharo\]   stops when called: (.*)', console)

    def when(what):
        return next((at for at, line in lines if what in line), None)
    calling, init, done = when('calling start_kernel'), when('Run /init as init'), when('probe: done')
    if calling is not None:
        result['seconds_to_init'] = round(init - calling, 2) if init is not None else None
        result['seconds_to_done'] = round(done - calling, 2) if done is not None else None
    result['hello'] = 'hello from /' in console
    probes = {}
    for _, line in lines:
        answer = re.search(r'probe: ([\w+]+): (ok.*|FAILED.*)', line)
        if answer:
            probes[answer.group(1)] = answer.group(2).strip()
        asked = re.search(r'probe: ([\w+]+)\?$', line)
        if asked:
            probes[asked.group(1)] = 'stopped the kernel'
    result['probes'] = probes
    stop = next((i for i, (_, line) in enumerate(lines) if '[pharo] stopped:' in line), None)
    if stop is not None:
        result['stopped'] = lines[stop][1].split('stopped: ', 1)[1]
        result['stack'] = [line.split(' in ', 1)[1] for _, line in lines[stop + 1:] if line.startswith('[pharo]   in ')]
        result['last_line'] = next((line for _, line in reversed(lines[:stop]) if line.strip()), '')
    elif lines:
        result['last_line'] = lines[-1][1]
    result['oops'] = [line for _, line in lines if re.search(r'WARNING:|BUG:|Oops|refused|not supported', line)][:20]
    (out / 'result.json').write_text(json.dumps(result, indent=1) + '\n')
    print(f"{result['name']}: {result.get('functions')} functions, {result.get('partly')} partly, "
          f"{result.get('stubbed')} not; hello {result['hello']}; "
          f"{result.get('stopped') or result['last_line'] if lines else result['errors'][:3]}")


def mib(size):
    return f'{size / 1e6:.1f}' if size else '-'


def table(works):
    results = [json.loads(path.read_text()) for work in works for path in sorted(pathlib.Path(work).glob('*/result.json'))]
    results.sort(key=lambda r: r.get('functions') or 0)

    def show(value):
        return '-' if value is None else value
    print('| Kernel | Functions | Stop at an instruction | Not translated | Undefined | Warnings | Bitcode MB '
          '| Build s | Translate s | Run image MB | To init s | Questions answered |')
    print('|---|---|---|---|---|---|---|---|---|---|---|---|')
    for r in results:
        fine = sum(1 for answer in r['probes'].values() if answer.startswith('ok'))
        reached = f"{fine} of {len(r['probes'])}" if r['probes'] else 'none'
        if 'stopped the kernel' in r['probes'].values():
            reached += ', then stops'
        print(f"| {r['name']} | {show(r.get('functions'))} | {show(r.get('partly'))} | {show(r.get('stubbed'))} "
              f"| {len(r['undefined_variables']) + len(r['undefined_functions'])} | {r['warning_count']} "
              f"| {mib(r['bitcode_bytes'])} | {show(r['build_seconds'])} | {show(r.get('translate_seconds'))} "
              f"| {mib(r.get('image_bytes'))} | {show(r.get('seconds_to_init'))} | {reached} |")
    for r in results:
        print(f"\n{r['name']}:")
        for key in ('not_taken', 'errors', 'failed_objects', 'warnings', 'undefined_variables', 'undefined_functions',
                    'module_asm', 'partly_names', 'stubbed_names', 'oops'):
            if r[key]:
                print(f"  {key} ({len(r[key])}): " + '; '.join(r[key][:25]))
        for name, answer in r['probes'].items():
            if not answer.startswith('ok'):
                print(f'  {name}: {answer}')
        if r.get('stopped'):
            print(f"  stopped: {r['stopped']}\n    in " + ', '.join(r['stack'][:14]))
        print(f"  last line: {r.get('last_line')}")


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--collect':
        collect(pathlib.Path(sys.argv[2]))
    elif len(sys.argv) > 1:
        table(sys.argv[1:])
    else:
        sys.exit(__doc__)
