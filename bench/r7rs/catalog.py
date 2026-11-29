"""Pinned R7RS catalog, input overrides and strict upstream-output validation."""
from pathlib import Path
import csv
import hashlib
import json
import math
import re

HERE = Path(__file__).resolve().parent
COUNT = re.compile(r'\A(?P<prefix>(?:\s|;[^\n]*(?:\n|$))*)(?P<count>\d+)(?=\s|;|\Z)')
CSV_PREFIX = '+!CSVLINE!+'


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def input_bytes(case, iterations=None):
    data = (HERE/case['input']).read_bytes()
    text = data.decode('utf-8')
    match = COUNT.match(text)
    if not match or int(match['count']) != case['default_iterations']:
        raise ValueError('Invalid iteration datum: '+case['name'])
    if iterations is None:
        return data
    if iterations < 1:
        raise ValueError('Iterations must be positive')
    # Change only the first numeric datum; preserve comments, sizes and oracle.
    return (text[:match.start('count')]+str(iterations)+text[match.end('count'):]).encode()


def catalog():
    if not (HERE/'upstream/PROVENANCE.json').is_file():
        raise SystemExit('Import the pinned workloads first. See bench/r7rs/README.md.')
    record = json.loads((HERE/'cases.json').read_text())
    assert record['schema_version'] == 1 and record['workload_count'] == 56
    assert len(record['cases']) == 56 and len({c['name'] for c in record['cases']}) == 56
    assert {d['name'] for d in record['skipped_duplicates']} == {'fib', 'sum'}
    for duplicate in record['skipped_duplicates']:
        assert sha(HERE.parents[1]/duplicate['existing']) == duplicate['existing_sha256']
    provenance = json.loads((HERE/'upstream/PROVENANCE.json').read_text())
    assert provenance['revision'] == record['upstream']['revision']
    for name, expected in provenance['files'].items():
        assert sha(HERE/'upstream'/name) == expected, name
    for case in record['cases']:
        assert re.fullmatch(r'[a-zA-Z0-9-]+', case['name']), case['name']
        assert sha(HERE/case['source']) == case['source_sha256'], case['name']
        assert sha(HERE/case['input']) == case['input_sha256'], case['name']
        input_bytes(case)
    return record


def parse_output(path):
    measurements = []
    stats = {}
    with Path(path).open(errors='replace') as stream:
        for line in stream:
            if line.strip() == 'Failed':
                raise ValueError('Upstream internal correctness diagnostic failed')
            if line.startswith(CSV_PREFIX):
                row = next(csv.reader([line[len(CSV_PREFIX):].strip()]))
                if len(row) != 3:
                    raise ValueError('Malformed upstream result: '+repr(row))
                implementation, name, value = row
                if value == 'INCORRECT':
                    raise ValueError('Upstream result predicate failed: '+name)
                seconds = float(value)
                if not math.isfinite(seconds) or seconds < 0:
                    raise ValueError('Invalid elapsed time: '+value)
                measurements.append(dict(implementation=implementation, name=name, seconds=seconds))
            for prefix, key in [('+!VILE-STATS!+', 'native'), ('+!VILE-HOST!+', 'host')]:
                if line.startswith(prefix):
                    if key in stats:
                        raise ValueError('Duplicate driver statistics')
                    stats[key] = json.loads(line[len(prefix):])
    if not measurements:
        raise ValueError('Missing checked upstream result')
    if len({m['name'] for m in measurements}) != len(measurements):
        raise ValueError('Duplicate upstream subcase names')
    return dict(measurements=measurements, stats=stats)
