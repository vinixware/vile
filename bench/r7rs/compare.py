#!/usr/bin/env python3
"""Serial R7RS build, oracle verification and upstream-style timing on the Mac."""
from pathlib import Path
import argparse
import fcntl
import json
import math
import os
import re
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import time
from catalog import HERE, catalog, input_bytes, parse_output, sha

ROOT = HERE.parents[1]
VARIANTS = ('interpreter-gc', 'native-gc', 'guile-3')


def atomic(path, value):
    temporary = path.with_suffix(path.suffix+'.tmp')
    temporary.write_text(json.dumps(value, indent=2)+'\n')
    temporary.replace(path)


def source_hashes():
    paths = {ROOT/'v.mod'}
    for folder in ['scheme', 'lexer', 'reader', 'unicode17', 'bench/r7rs']:
        paths.update(p for p in (ROOT/folder).rglob('*') if p.is_file()
                     and '__pycache__' not in p.parts and '_test.' not in p.name
                     and not p.name.endswith('_test.v'))
    for duplicate in catalog()['skipped_duplicates']:
        paths.add(ROOT/duplicate['existing'])
    return {str(p.relative_to(ROOT)): sha(p) for p in sorted(paths)}


def guard():
    catalog()
    if not (ROOT/'SHA256SUMS').is_file():
        raise RuntimeError('Run from a hash-verified validation snapshot, not the working checkout.')
    subprocess.run(['shasum', '-a', '256', '--quiet', '-c', 'SHA256SUMS'], cwd=ROOT, check=True)


def tool(env, key, candidates):
    found = env.get(key) or next((p for n in candidates if (p := shutil.which(n))), None)
    if not found:
        raise RuntimeError('Set '+key+' to the required executable.')
    return str(Path(found).resolve())


def idle(out, label):
    names = {'v', 'vtest', 'clang', 'make', 'guile-3.0'}
    for line in subprocess.check_output(['ps', '-axo', 'pid=,comm='], text=True).splitlines():
        parts = line.split(maxsplit=1)
        if len(parts) == 2 and (Path(parts[1]).name in names or Path(parts[1]).name.startswith('r7rs-driver-')):
            raise RuntimeError('Concurrent validation process: '+line)
    while True:
        cpu = subprocess.check_output(['top', '-l', '2', '-s', '1', '-n', '0'], text=True)
        (out/('idle-'+label+'.txt')).write_text(cpu)
        if float(re.findall(r'([0-9.]+)% idle', cpu)[-1]) >= 90:
            return
        print('Waiting for idle Mac before '+label, flush=True)
        time.sleep(1)


def tree_rss(pid):
    table = {}
    for line in subprocess.check_output(['ps', '-axo', 'pid=,ppid=,rss='], text=True).splitlines():
        fields = line.split()
        if len(fields) == 3:
            child, parent, rss = map(int, fields)
            table[child] = (parent, rss)
    descendants = {pid}
    while True:
        expanded = descendants | {p for p, (parent, _) in table.items() if parent in descendants}
        if expanded == descendants:
            return sum(table.get(p, (0, 0))[1] for p in descendants)
        descendants = expanded


def bounded_run(command, cwd, env, input_path, log, timeout, rss_limit_mb):
    started = time.monotonic()
    reason = None
    peak = 0
    with input_path.open('rb') as stdin, log.open('wb') as output:
        process = subprocess.Popen(command, cwd=cwd, env=env, stdin=stdin,
                                   stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
        try:
            while process.poll() is None:
                peak = max(peak, tree_rss(process.pid))
                if peak > rss_limit_mb*1024:
                    reason = 'memory-limit'
                elif time.monotonic()-started > timeout:
                    reason = 'timeout'
                elif log.stat().st_size > 64*1024*1024:
                    reason = 'output-limit'
                if reason:
                    try:
                        os.killpg(process.pid, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    try:
                        process.wait(timeout=2)
                    except subprocess.TimeoutExpired:
                        try:
                            os.killpg(process.pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
                    # A child compiler must not survive an early parent exit.
                    try:
                        os.killpg(process.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    break
                time.sleep(0.2)
            code = process.wait()
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
    return dict(returncode=code, status=reason or ('passed' if code == 0 else 'runtime-error'),
                process_ns=int((time.monotonic()-started)*1e9), peak_process_tree_rss_kib=peak)


def build(out, env, cases):
    compiler = tool(env, 'VEXE', ['v'])
    guile = tool(env, 'GUILE', ['guile-3.0', 'guile'])
    guild = tool(env, 'GUILD', ['guild-3.0', 'guild'])
    version = subprocess.check_output([guile, '--version'], text=True, env=env)
    if not re.search(r'\b3\.0\.', version):
        raise RuntimeError('Use Guile 3.0 for this comparison.')
    inputs = dict(sources=source_hashes(), tools={p: sha(p) for p in [compiler, guile, guild]},
                  guile=guile, guild=guild, guile_version=version, jobs={})
    saved = out/'build.json'
    if saved.exists():
        old = json.loads(saved.read_text())
        assert all(old[k] == inputs[k] for k in ['sources', 'tools', 'guile', 'guild', 'guile_version'])
        inputs = old
    for variant in VARIANTS[:2]:
        target = out/('r7rs-driver-'+variant)
        if variant in inputs['jobs']:
            assert sha(target) == inputs['jobs'][variant]['sha256']
            continue
        command = [compiler, '-no-parallel', '-new-compiler', '-no-retry-compilation', '-cc', 'clang',
                   '-prod', '-gc', 'boehm', '-d', 'use_bundled_libgc',
                   *(['-d', 'vile_native'] if variant == 'native-gc' else []),
                   '-path', str(ROOT)+'|@vlib', '-o', str(target), str(HERE/'main.v')]
        log = out/(variant+'-build.log')
        with log.open('wb') as output:
            result = subprocess.run(command, cwd=ROOT, env=env, stdout=output, stderr=subprocess.STDOUT)
        if result.returncode:
            raise RuntimeError(log.read_text(errors='replace')[-5000:])
        inputs['jobs'][variant] = dict(command=command, sha256=sha(target), passed=True)
        atomic(saved, inputs)
        print('Built '+variant, flush=True)
    common = (HERE/'upstream/src/common.scm').read_text()
    for case in cases:
        name = case['name']
        body = (HERE/case['source']).read_text()
        for variant, prelude in [('vile', HERE/'vile-prelude.scm'), ('guile', HERE/'upstream/src/Guile-prelude.scm')]:
            text = prelude.read_text()+'\n'+body+'\n'+common
            if variant == 'guile':
                text += '\n(gc)\n(run-benchmark)\n'
            (out/(variant+'-'+name+'.scm')).write_text(text)
        key = 'guile-'+name
        target = out/(key+'.go')
        if key in inputs['jobs']:
            if inputs['jobs'][key]['passed']:
                assert sha(target) == inputs['jobs'][key]['sha256']
            continue
        command = [guild, 'compile', '-O2', '-o', str(target), str(out/(key+'.scm'))]
        with (out/(key+'-build.log')).open('wb') as output:
            result = subprocess.run(command, cwd=ROOT, env=env, stdout=output, stderr=subprocess.STDOUT)
        inputs['jobs'][key] = dict(command=command, passed=result.returncode == 0,
                                  sha256=sha(target) if result.returncode == 0 else None)
        atomic(saved, inputs)
        print('Compiled '+key+': '+str(result.returncode == 0), flush=True)
    inputs['assembled_sources'] = {p.name: sha(p) for p in out.glob('*.scm')}
    atomic(saved, inputs)


def run_cases(args, out, env, cases):
    state = json.loads((out/'build.json').read_text())
    assert state['sources'] == source_hashes(), 'Source changed; build a fresh snapshot.'
    for name, expected in state['tools'].items():
        assert sha(name) == expected, name
    for name, expected in state['assembled_sources'].items():
        assert sha(out/name) == expected, name
    path = out/(args.phase+'.json')
    rows = json.loads(path.read_text()) if path.exists() else []
    settings = dict(iterations=args.iterations, timeout=args.timeout, rss_limit_mb=args.rss_limit_mb,
                    variants=args.variants, samples=1 if args.phase == 'verify' else args.samples)
    settings_path = out/(args.phase+'-settings.json')
    if settings_path.exists():
        old_settings = json.loads(settings_path.read_text())
        assert {k: v for k, v in old_settings.items() if k != 'cases'} == settings, 'Run settings changed; use a separate output.'
        settings['cases'] = sorted(set(old_settings['cases']) | {c['name'] for c in cases})
    else:
        settings['cases'] = [c['name'] for c in cases]
    atomic(settings_path, settings)
    done = {(r['name'], r['variant'], r['sample']) for r in rows}
    for ci, case in enumerate(cases):
        for sample in range(settings['samples']):
            variants = list(args.variants)
            rotation = (ci+sample) % len(variants)
            variants = variants[rotation:]+variants[:rotation]
            if sample % 2:
                variants.reverse()
            for variant in variants:
                if (case['name'], variant, sample) in done:
                    continue
                row = dict(name=case['name'], variant=variant, sample=sample, input_sha256=None)
                key = 'guile-'+case['name'] if variant == 'guile-3' else variant
                if not state['jobs'][key]['passed']:
                    row.update(status='compile-error', measurements=[])
                else:
                    if args.phase == 'measure':
                        idle(out, case['name']+'-'+variant+'-'+str(sample))
                    # Fresh fixtures and outputs; only this child process group can be terminated.
                    with tempfile.TemporaryDirectory(prefix='r7rs-'+case['name']+'-', dir=out) as folder:
                        work = Path(folder)
                        shutil.copytree(HERE/'upstream/inputs', work/'inputs')
                        (work/'outputs').mkdir()
                        data = input_bytes(case, args.iterations)
                        input_path = work/'stdin.input';input_path.write_bytes(data)
                        import hashlib
                        row['input_sha256'] = hashlib.sha256(data).hexdigest()
                        if variant == 'guile-3':
                            command = [state['guile'], '--no-auto-compile', '-q', '-c',
                                       '(load-compiled '+json.dumps(str(out/(key+'.go')))+')']
                        else:
                            binary = out/('r7rs-driver-'+variant)
                            assert sha(binary) == state['jobs'][variant]['sha256']
                            command = [str(binary), str(out/('vile-'+case['name']+'.scm'))]
                        log = out/(args.phase+'-'+case['name']+'-'+variant+'-'+str(sample)+'.log')
                        row.update(bounded_run(command, work, env, input_path, log, args.timeout, args.rss_limit_mb))
                        row.update(command=command, log=log.name)
                        if row['status'] == 'passed':
                            try:
                                row.update(parse_output(log))
                                if variant != 'guile-3':
                                    assert 'host' in row['stats'], 'Missing completed Vile bridge statistics'
                                    if variant == 'native-gc':
                                        assert 'native' in row['stats'], 'Missing native statistics'
                                    else:
                                        assert 'native' not in row['stats'], 'Interpreter unexpectedly entered native mode'
                            except (ValueError, AssertionError, KeyError) as error:
                                row.update(status='oracle-error', error=str(error))
                rows.append(row);atomic(path, rows)
                print(args.phase, case['name'], variant, sample, row['status'], flush=True)
    return rows


def report(out):
    rows = json.loads((out/'measure.json').read_text())
    settings = json.loads((out/'measure-settings.json').read_text())
    expected = {(name, variant, sample) for name in settings['cases'] for variant in settings['variants']
                for sample in range(settings['samples'])}
    found = {(r['name'], r['variant'], r['sample']) for r in rows}
    assert len(found) == len(rows) and found == expected, 'Measurement phase incomplete; preserve and resume it.'
    results = {}
    for row in rows:
        key = (row['name'], row['variant'])
        results.setdefault(key, []).append(row)
    lines = ['# R7RS upstream results', '',
             'These are upstream cold/first-use loop timings, not suite-v3 prepared timings. Native compilation during the timed loop is included. Original predicates check the final loop result; this is not an independent four-input oracle.', '',
             '| Workload | Variant | Passed / samples | Median upstream seconds |',
             '|---|---|---:|---:|']
    for (name, variant), group in sorted(results.items()):
        passed = [r for r in group if r['status'] == 'passed']
        # Keep subcases separate rather than silently collapsing multiple CSV rows.
        subcases = sorted({m['name'] for r in passed for m in r['measurements']})
        if not subcases:
            lines.append(f'| {name} | {variant} | 0 / {len(group)} | — |')
        for subcase in subcases:
            values = [m['seconds'] for r in passed for m in r['measurements'] if m['name'] == subcase]
            lines.append(f'| {subcase} | {variant} | {len(values)} / {len(group)} | {statistics.median(values):.9f} |')
    failures = [dict(name=r['name'], variant=r['variant'], sample=r['sample'], status=r['status'])
                for r in rows if r['status'] != 'passed']
    (out/'REPORT.md').write_text('\n'.join(lines)+'\n')
    atomic(out/'failures.json', failures)
    print(out/'REPORT.md')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['list', 'build', 'verify', 'measure', 'report'])
    parser.add_argument('--output', type=Path, default=Path('r7rs-results-v1'))
    parser.add_argument('--cases', nargs='+')
    parser.add_argument('--variants', nargs='+', choices=VARIANTS, default=list(VARIANTS))
    parser.add_argument('--iterations', type=int, help='Override only the input repetition datum; keep workload sizes/oracles.')
    parser.add_argument('--samples', type=int, default=9)
    parser.add_argument('--timeout', type=float, default=300)
    parser.add_argument('--rss-limit-mb', type=int, default=1024)
    parser.add_argument('--lock-held', action='store_true', help='The parent snapshot launcher already holds the shared Mac lock.')
    parser.add_argument('--lock-file', type=Path, default=Path.home()/'.cache/vile/mac-validation.lock',
                        help='Lock shared by benchmark snapshots on this host.')
    args = parser.parse_args()
    record = catalog();cases = record['cases']
    if args.cases:
        unknown = set(args.cases)-{c['name'] for c in cases}
        if unknown:
            parser.error('Unknown or duplicate workload: '+', '.join(sorted(unknown)))
        cases = [c for c in cases if c['name'] in args.cases]
    if args.phase == 'list':
        for c in cases:
            print(c['name'], c['category'], 'iterations='+str(c['default_iterations']))
        return
    if sys.platform != 'darwin':
        parser.error('Use the Mac validation host for builds, tests and measurements.')
    if args.samples < 1 or args.timeout <= 0 or args.rss_limit_mb < 1 or (args.iterations is not None and args.iterations < 1):
        parser.error('Samples, timeout, RSS limit and iteration override must be positive.')
    out = args.output if args.output.is_absolute() else ROOT/args.output
    out = out.resolve()
    if out == ROOT or out == ROOT/'bench' or ROOT/'bench' in out.parents:
        parser.error('Keep generated artifacts outside bench and outside the source root itself.')
    out.mkdir(parents=True, exist_ok=True)
    lock = None
    if not args.lock_held:
        lock_path = args.lock_file
        lock_path.parent.mkdir(exist_ok=True, parents=True)
        lock = lock_path.open('a');fcntl.flock(lock, fcntl.LOCK_EX|fcntl.LOCK_NB)
    env = dict(os.environ, VJOBS='1', VFLAGS='-no-parallel', MAKEFLAGS='-j1', GUILE_AUTO_COMPILE='0', VILE_NATIVE_CACHE='off')
    for key in ['CPATH', 'C_INCLUDE_PATH', 'CPLUS_INCLUDE_PATH', 'OBJC_INCLUDE_PATH', 'SDKROOT']:
        env.pop(key, None)
    if any(env.get(k) is not None for k in ['GUILE_JIT_THRESHOLD', 'GUILE_JIT_STOP_AFTER', 'GUILE_JIT_LOG']):
        parser.error('Keep Guile default JIT settings.')
    guard()
    if args.phase == 'build':
        build(out, env, cases)
    elif args.phase in ['verify', 'measure']:
        rows = run_cases(args, out, env, cases)
    else:
        report(out)
    guard()
    if lock:
        lock.close()
    if args.phase == 'verify' and any(r['status'] != 'passed' for r in rows):
        raise SystemExit(1)


if __name__ == '__main__':
    main()
