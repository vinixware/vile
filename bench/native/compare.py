#!/usr/bin/env python3
"""Checked shared-language benchmarks; builds, verification and timing are separate."""
from pathlib import Path
import argparse
import hashlib
import json
import math
import os
import re
import shutil
import statistics
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
VARIANTS = ['interpreter-arena', 'interpreter-gc', 'native-arena', 'native-gc', 'guile-3']
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('phase', choices=['build', 'verify', 'scaling', 'measure', 'report'])
parser.add_argument('--suite', choices=['native', 'wm'], default='native')
parser.add_argument('--output')
parser.add_argument('--samples', type=int, default=31)
parser.add_argument('--native-cache', choices=['off', 'reuse'], default='off',
                    help='off records first-use compilation; reuse shares an isolated cache across phases')
args = parser.parse_args()
DRIVERS = ROOT / 'bench' / args.suite
sys.path.insert(0, str(DRIVERS))
from catalog import guile_wrapper, vile_source, validate_catalog, SCALING_CASES
args.output = args.output or ('native-results-v3' if args.suite == 'native' else 'wm-results-v1')
if sys.platform != 'darwin':
    sys.exit('Run on the Mac validation host under the shared validation lock.')
if not 3 <= args.samples <= 101:
    sys.exit('Use 3..101 measured samples.')
out = (ROOT / args.output).resolve()
if out == ROOT / 'bench' or ROOT / 'bench' in out.parents:
    sys.exit('Keep output outside bench so artifacts are separate from source inputs.')
env = dict(os.environ, VJOBS='1', VFLAGS='-no-parallel', MAKEFLAGS='-j1', GUILE_AUTO_COMPILE='0')
env['VILE_NATIVE_CACHE'] = 'off' if args.native_cache == 'off' else str(out / 'native-cache')
native_environment = {k:env.get(k) for k in ['VILE_NATIVE_CACHE', 'CPATH', 'C_INCLUDE_PATH',
    'CPLUS_INCLUDE_PATH', 'OBJC_INCLUDE_PATH', 'SDKROOT', 'MACOSX_DEPLOYMENT_TARGET', 'DEVELOPER_DIR']}
if any(env.get(k) is not None for k in ['GUILE_JIT_THRESHOLD', 'GUILE_JIT_STOP_AFTER', 'GUILE_JIT_LOG']):
    sys.exit('Use Guile default JIT settings for this comparison.')
record = json.loads((DRIVERS / 'cases.json').read_text())
cases = record['cases']
assert len({c['name'] for c in cases}) == len(cases)
assert all(re.fullmatch('[a-z0-9-]+', c['name']) for c in cases)


def sha(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as stream:
        while chunk := stream.read(256 * 1024):
            h.update(chunk)
    return h.hexdigest()


def atomic(name, value, compact=False):
    target = out / name
    temporary = target.with_suffix('.tmp')
    temporary.write_text(json.dumps(value, indent=None if compact else 2) + '\n')
    temporary.replace(target)


def source_hashes():
    paths = {ROOT / 'v.mod', ROOT / 'main.v', Path(__file__).resolve(), ROOT / record['original_cases_path']}
    for folder in ['scheme', 'lexer', 'reader', 'unicode17', 'bench/native', 'bench/' + args.suite]:
        paths.update(p for p in (ROOT / folder).rglob('*') if p.is_file() and p.suffix in {'.v', '.h', '.scm', '.sld', '.vile', '.tsv', '.json', '.py'})
    return {str(p.relative_to(ROOT)): sha(p) for p in sorted(paths)}


def source_guard():
    validate_catalog(record, ROOT)
    if (ROOT / 'SHA256SUMS').is_file():
        subprocess.run(['shasum', '-a', '256', '--quiet', '-c', 'SHA256SUMS'], cwd=ROOT, check=True)
    assert sha(ROOT / record['original_cases_path']) == record['original_cases_sha256']
    for case in cases:
        assert sha(ROOT / case['source']) == case['source_sha256'], case['name']


def idle():
    names = {'v', 'vtest', 'clang', 'clang-17', 'clang-18', 'ld', 'make', 'ninja', 'port', 'guile-3.0', 'guile-2.2'}
    busy = []
    for line in subprocess.check_output(['ps', '-axo', 'pid=,comm='], text=True).splitlines():
        parts = line.split(maxsplit=1)
        if len(parts) == 2:
            name = Path(parts[1]).name
            if name in names or name.startswith('shared-bench-') or name.startswith('native-bench-'):
                busy.append(line)
    if busy:
        raise RuntimeError('Mac is busy: ' + repr(busy))


def idle_record(name):
    idle()
    cpu = subprocess.check_output(['top', '-l', '2', '-s', '1', '-n', '0'], text=True)
    (out / name).write_text(cpu)
    assert float(re.findall(r'([0-9.]+)% idle', cpu)[-1]) >= 90, cpu


def logged(command, label):
    with (out / (label + '.log')).open('wb') as output:
        result = subprocess.run(command, cwd=ROOT, env=env, stdout=output, stderr=subprocess.STDOUT, timeout=300)
    if result.returncode:
        raise RuntimeError((out / (label + '.log')).read_text()[-5000:])


def executable(key, names):
    path = os.environ.get(key) or next((found for name in names if (found := shutil.which(name))), None)
    if path is None:
        sys.exit('Set ' + key + ' to the executable; it is outside PATH.')
    return str(Path(path).resolve())




source_guard()
if args.phase == 'build':
    out.mkdir(exist_ok=True)
    compiler = executable('VEXE', ['v'])
    guile = executable('GUILE', ['guile-3.0', 'guile'])
    guild = executable('GUILD', ['guild-3.0', 'guild'])
    version = subprocess.check_output([guile, '--version'], env=env, text=True)
    assert re.search(r'\b3\.0\.', version), version
    native_compilers = sorted({shutil.which('clang'), subprocess.check_output(['xcrun', '--find', 'clang'], text=True).strip()})
    dependencies = [compiler, guile, guild, *native_compilers]
    libraries = subprocess.check_output(['otool', '-L', guile], text=True)
    dependencies.extend(line.strip().split(' ', 1)[0] for line in libraries.splitlines()[1:] if line.strip().startswith('/opt/local/'))
    inputs = source_hashes()
    tools = {p: sha(p) for p in dependencies}
    state_path = out / 'build-state.json'
    state = json.loads(state_path.read_text()) if state_path.exists() else dict(sources=inputs, tools=tools, jobs={})
    assert state['sources'] == inputs and state['tools'] == tools, 'Build inputs changed; use fresh output.'
    flags = [compiler, '-no-parallel', '-new-compiler', '-no-retry-compilation', '-cc', 'clang', '-prod', '-path', str(ROOT) + '|@vlib']
    jobs = []
    for variant in VARIANTS[:-1]:
        gc_flags = ['-gc', 'none'] if variant.endswith('arena') else ['-gc', 'boehm', '-d', 'use_bundled_libgc']
        native_flags = ['-d', 'vile_native'] if variant.startswith('native-') else []
        target = out / ('shared-bench-' + variant)
        jobs.append((target, [*flags, *gc_flags, *native_flags, '-o', str(target), str(ROOT / 'bench/native/main.v')]))
    for case in cases:
        source = out / ('guile-' + case['name'] + '.scm')
        source.write_text(guile_wrapper(case, ROOT))
        (out / ('vile-' + case['name'] + '.scm')).write_text(vile_source(case, ROOT))
        target = out / ('guile-' + case['name'] + '.go')
        jobs.append((target, [guild, 'compile', '-O2', '-o', str(target), str(source)]))
    atomic('build-state.json', state)
    for target, command in jobs:
        if target.name in state['jobs']:
            assert sha(target) == state['jobs'][target.name]
            continue
        idle()
        logged(command, target.name + '-build')
        source_guard()
        assert source_hashes() == inputs and all(sha(p) == h for p, h in tools.items())
        state['jobs'][target.name] = sha(target)
        atomic('build-state.json', state)
        print('Built', target.name, flush=True)
    artifacts = [target for target, _ in jobs] + list(out.glob('*.scm'))
    atomic('hashes.json', {str(p): sha(p) for p in [*dependencies, *artifacts]})
    atomic('config.json', dict(schema_version=3, suite=args.suite, seed_values=record['seed_values'], sources=inputs, compiler=compiler, guile=guile, guild=guild,
          guile_version=version, native_compiler_version=subprocess.check_output(['clang', '--version'], text=True),
          v_common_flags=flags[1:], guile_compile_flags=['-O2'], variants=VARIANTS, cases=cases, samples=args.samples,
          excluded_warmup_process_samples=1, cpu=subprocess.check_output(['sysctl', '-n', 'machdep.cpu.brand_string'], text=True).strip(),
          memory_bytes=int(subprocess.check_output(['sysctl', '-n', 'hw.memsize'], text=True)),
          os_version=subprocess.check_output(['sw_vers'], text=True), dependency_libraries=libraries,
          guile_environment={k:env.get(k) for k in ['GUILE_AUTO_COMPILE','GUILE_JIT_THRESHOLD','GUILE_JIT_STOP_AFTER','GUILE_JIT_LOG']},
          native_cache=args.native_cache, native_environment=native_environment,
          scaling_protocol=dict(calls=[4, 400], repetitions=3, minimum_total_time_ratio=20),
          timing='prepared varying-input shared batch; setup and first-use compilation excluded; first-call and whole-process durations separate',
          compatibility='Per-engine imports occur before timing; timed benchmark definitions and batch loop are identical.'))
    idle()
    sys.exit()

config = json.loads((out / 'config.json').read_text())
hashes = json.loads((out / 'hashes.json').read_text())
assert args.samples == config['samples'], 'Use the sample count recorded at build.'
assert args.native_cache == config['native_cache'] and native_environment == config['native_environment'], 'Native cache policy or compiler environment changed; use fresh output.'


def guard():
    source_guard()
    assert source_hashes() == config['sources']
    for p, digest in hashes.items():
        assert sha(p) == digest, p


def checked(case, variant, calls=None):
    calls = case['batch_calls'] if calls is None else calls
    if variant == 'guile-3':
        assert calls == case['batch_calls'], 'Guile batch size is compiled into its wrapper.'
        command = [config['guile'], '--no-auto-compile', '-q', '-c', '(load-compiled ' + json.dumps(str(out / ('guile-' + case['name'] + '.go'))) + ')']
    else:
        command = [str(out / ('shared-bench-' + variant)), case['name'], str(out / ('vile-' + case['name'] + '.scm')), str(case['expected']), str(calls), str(case['warmup_calls'])]
    idle()
    start = time.monotonic_ns()
    result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=90)
    duration = time.monotonic_ns() - start
    if result.returncode:
        raise RuntimeError(repr(command) + '\n' + result.stdout + '\n' + result.stderr)
    row = json.loads(result.stdout)
    assert row['name'] == case['name'] and row['result'] == case['expected']
    assert row['calls'] == calls and row['warmup_calls'] == case['warmup_calls']
    assert row['elapsed_ns'] > 0 and row['first_call_ns'] > 0
    for field in ['native_hits', 'native_deopts', 'warmup_native_hits', 'warmup_native_deopts']:
        assert isinstance(row[field], int) and row[field] >= 0
        if not variant.startswith('native-'):
            assert row[field] == 0
    for field in ['cache_hits', 'compilations', 'warmup_cache_hits', 'warmup_compilations']:
        if variant == 'guile-3':
            row[field] = 0
        assert isinstance(row[field], int) and row[field] >= 0
        if not variant.startswith('native-'):
            assert row[field] == 0
    return dict(row, variant=variant, process_ns=duration)


guard()
if args.phase == 'verify':
    path = out / 'verification.json'
    verified = json.loads(path.read_text()) if path.exists() else []
    done = {(r['name'], r['variant']) for r in verified}
    for case in cases:
        for variant in VARIANTS:
            if (case['name'], variant) in done:
                continue
            verified.append(checked(case, variant))
            atomic('verification.json', verified)
        print('Verified', case['name'], flush=True)
    assert len(verified) == len(cases) * len(VARIANTS)
    guard()
    sys.exit()

if args.phase == 'scaling':
    verified = json.loads((out / 'verification.json').read_text())
    assert len(verified) == len(cases) * len(VARIANTS), 'Finish verification first.'
    path = out / 'scaling.json'
    groups = json.loads(path.read_text()) if path.exists() else {}
    for case in cases:
        if case['name'] not in SCALING_CASES:
            continue
        for variant in ['native-arena', 'native-gc']:
            key = case['name'] + '/' + variant
            if key in groups and groups[key]['passed']:
                continue
            idle_record('scaling-idle-' + key.replace('/', '-') + '.txt')
            samples = []
            for repeat in range(3):
                for count in ([4, 400] if repeat % 2 == 0 else [400, 4]):
                    samples.append(dict(checked(case, variant, count), repeat=repeat))
            ratio = statistics.median(r['elapsed_ns'] for r in samples if r['calls'] == 400) / statistics.median(r['elapsed_ns'] for r in samples if r['calls'] == 4)
            groups[key] = dict(samples=samples, total_time_ratio=ratio, passed=ratio >= 20)
            atomic('scaling.json', groups)
            assert groups[key]['passed'], 'Repeated work may have been optimized away: ' + key + ' ratio=' + str(ratio)
            print('Scaling', key, ratio, flush=True)
    guard()
    sys.exit()

if args.phase == 'measure':
    scaling = json.loads((out / 'scaling.json').read_text())
    assert len(scaling) == len(SCALING_CASES) * 2 and all(g['passed'] for g in scaling.values()), 'Finish scaling checks first.'
    verified = json.loads((out / 'verification.json').read_text())
    assert len(verified) == len(cases) * len(VARIANTS), 'Finish verification first.'
    rows = json.loads((out / 'samples.json').read_text()) if (out / 'samples.json').exists() else []
    done = {(r['sample'], r['name'], r['variant']) for r in rows}
    for ci, case in enumerate(cases):
        if all((s, case['name'], v) in done for s in range(args.samples + 1) for v in VARIANTS):
            continue
        idle_record('idle-' + case['name'] + '.txt')
        for sample in range(args.samples + 1):
            offset = (sample + ci) % len(VARIANTS)
            variants = VARIANTS[offset:] + VARIANTS[:offset]
            if sample % 2:
                variants.reverse()
            for variant in variants:
                if (sample, case['name'], variant) in done:
                    continue
                rows.append(dict(checked(case, variant), sample=sample))
                atomic('samples.json', rows, compact=True)
        print('Measured', case['name'], flush=True)
    guard()
else:
    rows = json.loads((out / 'samples.json').read_text())

measured = [r for r in rows if r['sample'] > 0]
assert len(rows) == (args.samples + 1) * len(cases) * len(VARIANTS)
assert len(measured) == args.samples * len(cases) * len(VARIANTS)
medians = {}
for case in cases:
    name = case['name']
    medians[name] = dict(category=case['category'], batch_calls=case['batch_calls'], variants={})
    for variant in VARIANTS:
        subset = [r for r in measured if r['name'] == name and r['variant'] == variant]
        assert len(subset) == args.samples
        values = [r['elapsed_ns'] / r['calls'] for r in subset]
        q1, _, q3 = statistics.quantiles(values, n=4, method='inclusive')
        medians[name]['variants'][variant] = dict(per_call_ns=statistics.median(values), q1_ns=q1, q3_ns=q3,
            min_ns=min(values), max_ns=max(values), first_call_ns=statistics.median(r['first_call_ns'] for r in subset),
            whole_process_ns=statistics.median(r['process_ns'] for r in subset),
            median_native_hits=statistics.median(r['native_hits'] for r in subset),
            median_native_deopts=statistics.median(r['native_deopts'] for r in subset),
            median_warmup_native_hits=statistics.median(r['warmup_native_hits'] for r in subset),
            median_warmup_native_deopts=statistics.median(r['warmup_native_deopts'] for r in subset),
            **{'median_' + field:statistics.median(r[field] for r in subset)
               for field in ['cache_hits','compilations','warmup_cache_hits','warmup_compilations']})
summary = {}
for category in ['all', *sorted({c['category'] for c in cases})]:
    names = [c['name'] for c in cases if category == 'all' or c['category'] == category]
    summary[category] = {}
    for variant in VARIANTS[:-1]:
        ratios = [medians[n]['variants']['guile-3']['per_call_ns'] / medians[n]['variants'][variant]['per_call_ns'] for n in names]
        summary[category][variant] = dict(cases=len(names), geometric_mean_speedup=math.exp(statistics.mean(math.log(r) for r in ratios)), faster_cases=sum(r>1 for r in ratios), slower_cases=sum(r<1 for r in ratios))
atomic('results.json', dict(config=config, medians=medians, summary=summary, measured_rows=len(measured), warmup_rows=len(rows)-len(measured)))
print(json.dumps(summary, indent=2), flush=True)
