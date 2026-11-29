#!/usr/bin/env python3
"""Refresh the pinned, unmodified R7RS workloads and their input fixtures."""
from pathlib import Path
import argparse
import hashlib
import json
import re
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
REVISION = '85f6acdc4cc4e2b857f307ba56bd0ba931dcccd1'
URL = 'https://github.com/ecraven/r7rs-benchmarks'
DUPLICATES = {
    'fib': {'existing': 'bench/native/fib-20.scm',
            'reason': 'Same exact-integer, naive recursive Fibonacci kernel; only the input size differs.'},
    'sum': {'existing': 'bench/native/tail-sum-10k.scm',
            'reason': 'Same exact-integer descending summation kernel; do versus named let does not add a separate workload.'},
}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('checkout', type=Path)
    args = parser.parse_args()
    upstream = args.checkout.resolve()
    revision = subprocess.check_output(['git', '-C', str(upstream), 'rev-parse', 'HEAD'], text=True).strip()
    if revision != REVISION:
        raise SystemExit(f'Expected pinned revision {REVISION}; found {revision}')
    subprocess.run(['git', '-C', str(upstream), 'diff', '--exit-code', 'HEAD'], check=True)
    if subprocess.check_output(['git', '-C', str(upstream), 'status', '--porcelain'], text=True).strip():
        raise SystemExit('Use a clean checkout of the pinned upstream revision.')
    groups = {}
    for group, names in re.findall(r'^([A-Z_]+)_BENCHMARKS="([^"$]+)"', (upstream/'bench').read_text(), re.M):
        groups.update({name: group.lower() for name in names.split()})
    sources = [p for p in sorted((upstream/'src').glob('*.scm'))
               if re.search(r'\(define\s+\(run-benchmark\)', p.read_text())]
    if len(sources) != 58:
        raise SystemExit('Upstream workload inventory changed; review duplicates before importing.')
    vendor = HERE/'upstream'
    vendor.mkdir(exist_ok=True)
    copied = {}

    def copy(relative):
        source = upstream/relative
        target = vendor/relative
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists() and sha(target) != sha(source):
            raise SystemExit(f'Local vendored file changed: {target}')
        shutil.copy2(source, target)
        copied[relative] = sha(source)

    cases = []
    for source in sources:
        if source.stem in DUPLICATES:
            continue
        input_path = 'inputs/'+source.stem+'.input'
        copy('src/'+source.name)
        copy(input_path)
        input_text = (upstream/input_path).read_text()
        count = re.match(r'(?:\s|;[^\n]*(?:\n|$))*(\d+)', input_text)
        assert count and int(count[1]) > 0, source.name
        cases.append(dict(name=source.stem, category=groups.get(source.stem, 'upstream-extra'),
                          source='upstream/src/'+source.name, input='upstream/'+input_path,
                          source_sha256=sha(source), input_sha256=sha(upstream/input_path),
                          default_iterations=int(count[1]), upstream_default=source.stem in groups,
                          note=('Upstream omits this unfinished reader-conformance workload from its usual list.'
                                if source.stem == 'read0' else '')))
    for relative in ['src/common.scm', 'src/Guile-prelude.scm', 'src/common-postlude.scm', 'README.org']:
        copy(relative)
    for path in sorted((upstream/'inputs').rglob('*')):
        if path.is_file() and path.suffix != '.input':
            copy(str(path.relative_to(upstream)))
    record = dict(schema_version=1, upstream=dict(url=URL, revision=REVISION),
                  workload_count=len(cases), cases=cases,
                  skipped_duplicates=[dict(name=name, existing_sha256=sha(HERE.parents[1]/data['existing']), **data)
                                      for name, data in DUPLICATES.items()],
                  methodology='Unmodified upstream workloads, input sizes, hide helper and result predicates; separate from suite v3.')
    (HERE/'cases.json').write_text(json.dumps(record, indent=2)+'\n')
    (vendor/'PROVENANCE.json').write_text(json.dumps(dict(url=URL, revision=REVISION, files=copied,
        attribution='Upstream README credits Larceny, Gabriel and Gambit. Original per-file notices are retained; no new blanket license is assigned.'), indent=2)+'\n')
    (vendor/'SHA256SUMS').write_text(''.join(h+'  '+name+'\n' for name, h in sorted(copied.items())))
    print(f'Imported {len(cases)} workloads; skipped {", ".join(DUPLICATES)}.')


if __name__ == '__main__':
    main()
