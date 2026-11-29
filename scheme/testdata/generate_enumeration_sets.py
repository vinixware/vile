#!/usr/bin/env python3
"""Independent Python integer/set reference for word-boundary enumeration tests."""
from pathlib import Path
from random import Random

rng = Random(20261115)
rows = []
for size in (0, 1, 2, 63, 64, 65, 127, 128, 129):
    full = (1 << size) - 1
    cases = [(0, 0), (full, 0), (full, full)]
    cases += [(rng.getrandbits(size), rng.getrandbits(size)) for _ in range(6)]
    def datum(mask):
        return '(' + ' '.join(f's{i}' for i in range(size) if mask & (1 << i)) + ')'
    for a, b in cases:
        rows.append('\t'.join(map(str, (size, datum(a), datum(b), datum(a | b),
            datum(a & b), datum(a & ~b), datum(full ^ a), '#t' if a & ~b == 0 else '#f'))))
Path(__file__).with_name('enumeration_sets.tsv').write_text('\n'.join(rows) + '\n')
