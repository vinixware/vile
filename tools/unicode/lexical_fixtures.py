#!/usr/bin/env python3
"""Verify (or --write) independent lexical fixtures from pinned Unicode17 data."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
INITIAL = set('Lu Ll Lt Lm Lo Mn Nl No Pc Pd Po Sm Sc Sk So Co'.split())
SUBSEQUENT_EXTRA = {'Mc', 'Me', 'Nd'}


def load_categories(data: Path) -> list[str]:
    categories = ['Cn'] * 0x110000
    first = None
    for line in (data / 'UnicodeData.txt').read_text().splitlines():
        fields = line.split(';')
        cp, category = int(fields[0], 16), fields[2]
        if fields[1].endswith(', First>'):
            assert first is None
            first = cp
        elif fields[1].endswith(', Last>'):
            assert first is not None
            categories[first:cp + 1] = [category] * (cp - first + 1)
            first = None
        else:
            assert first is None
            categories[cp] = category
    assert first is None
    return categories


def load_folds(data: Path) -> dict[int, list[int]]:
    folds = {}
    for line in (data / 'CaseFolding.txt').read_text().splitlines():
        fields = line.split('#')[0].strip().split(';')
        if len(fields) > 2 and fields[1].strip() in {'C', 'F'}:
            cp = int(fields[0], 16)
            assert cp not in folds
            folds[cp] = [int(value, 16) for value in fields[2].split()]
    return folds


def build_outputs() -> dict[str, str]:
    data = ROOT / 'tools/unicode/data'
    manifest = json.loads((ROOT / 'tools/unicode/data-manifest.json').read_text())['files']
    inputs = {name: manifest[name] for name in ['UnicodeData.txt', 'CaseFolding.txt']}
    for name, item in inputs.items():
        assert hashlib.sha256((data / name).read_bytes()).hexdigest() == item['sha256']
    categories = load_categories(data)

    def mask(cp: int) -> int:
        category = categories[cp]
        # ASCII initials belong to lexer's separately tested R7 byte alphabet.
        # These shared scalar helpers provide the selected nonASCII categories.
        initial = cp > 127 and (category in INITIAL or cp in {0x200c, 0x200d})
        subsequent = initial or category in SUBSEQUENT_EXTRA
        whitespace = cp == 0x85 or category in {'Zs', 'Zl', 'Zp'}
        intraline = cp == 9 or category == 'Zs'
        return int(initial) | (int(subsequent) << 1) | (int(whitespace) << 2) | (int(intraline) << 3)

    checksum = 14695981039346656037
    counts = [0] * 4
    points = set()
    previous = None
    for cp in range(0x110000):
        bits = mask(cp)
        checksum = ((checksum ^ bits) * 1099511628211) & ((1 << 64) - 1)
        for bit in range(4):
            counts[bit] += bool(bits & (1 << bit))
        if cp >= 128 and bits != previous:
            points.update([cp - 1, cp])
        previous = bits
    points = {cp for cp in points if cp >= 128 and not 0xd800 <= cp <= 0xdfff}
    folds = load_folds(data)
    report = {
        'inputs': inputs,
        'mask_hash_fnv1a64': str(checksum),
        'counts': counts,
        'fold_mappings': len(folds),
        'category_boundary_points': len(points),
        'policy': 'R6 nonASCII categories plus selected ZWNJ/ZWJ; R7 ASCII initial/peculiar grammar tested separately; Unicode17 full C/F folds, no Turkic override',
    }
    return {
        'reader/testdata/unicode17-full-fold.tsv': ''.join(
            f'{cp:X}\t' + ' '.join(f'{value:X}' for value in mapping) + '\n'
            for cp, mapping in sorted(folds.items())
        ),
        'lexer/testdata/unicode17-category-boundaries.tsv': ''.join(
            f'{cp:X}\t{mask(cp) & 3}\n' for cp in sorted(points)
        ),
        'unicode17/testdata/lexical17.txt': str(checksum) + '\n' + '\n'.join(map(str, counts)) + '\n',
        'tools/unicode/lexical-manifest.json': json.dumps(report, indent=2) + '\n',
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--write', action='store_true')
    args = parser.parse_args()
    outputs = build_outputs()
    for name, expected in outputs.items():
        path = ROOT / name
        if args.write:
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_text(expected)
        else:
            assert path.read_text() == expected, f'stale lexical fixture: {name}'
    print(f'{len(outputs)} lexical fixtures {"written" if args.write else "verified"}')


if __name__ == '__main__':
    main()
