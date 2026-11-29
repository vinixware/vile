"""Independent Python integer arithmetic references; deterministic, no V code."""
import math
import pathlib
import random
import struct

root = pathlib.Path(__file__).parent
rng = random.Random(0x735c41)
MIN, MAX = -(1 << 63), (1 << 63) - 1

def fbits(value):
    return struct.pack('>d', value).hex()

def source(value, floating):
    return ('f', fbits(float(value))) if floating else ('i', str(value))

def integer_of(kind, text):
    return int(struct.unpack('>d', bytes.fromhex(text))[0]) if kind == 'f' else int(text)

def negative(kind, text):
    return bool(int(text, 16) >> 63) if kind == 'f' else int(text) < 0

def expected(value, floating, zero_negative):
    if floating:
        result = float(value) if value else math.copysign(0.0, -1 if zero_negative else 1)
        return 'f:' + fbits(result)
    return 'i:' + str(value)

pairs = []
edges = [MIN, MIN + 1, -9007199254740993, -5, -2, -1, 0, 1, 2, 5, 9007199254740993, MAX - 1, MAX]
for a in edges:
    for b in edges:
        if b == 0:
            continue
        for af, bf in [(False, False), (False, True), (True, False), (True, True)]:
            pairs.append((*source(a, af), *source(b, bf)))
for _ in range(1000):
    a, b = rng.randint(MIN, MAX), rng.randint(MIN, MAX)
    if not b:
        b = 1
    af, bf = bool(rng.randrange(2)), bool(rng.randrange(2))
    pairs.append((*source(a, af), *source(b, bf)))
for _ in range(400):
    a = float(math.trunc(math.ldexp(float(rng.randrange(1 << 52, 1 << 53)), rng.randrange(-52, 972))))
    if rng.randrange(2):
        a = -a
    b = rng.choice(edges)
    if b == 0:
        b = 1
    pair = ('f', fbits(a), 'i', str(b))
    pairs.append(pair)
    pairs.append((pair[2], pair[3], pair[0], pair[1]))
for a in [0.0, -0.0, 1.0, -1.0, float.fromhex('0x1.fffffffffffffp+1023')]:
    for b in [float(1 << 63), -float(1 << 63), 1e200, -1e200]:
        pairs.append(('f', fbits(a), 'f', fbits(b)))

rows = ['# a-kind a-value b-kind b-value truncate-q truncate-r floor-q floor-r']
for ak, av, bk, bv in pairs:
    a, b = integer_of(ak, av), integer_of(bk, bv)
    tq = abs(a) // abs(b)
    if (a < 0) != (b < 0):
        tq = -tq
    tr = a - b * tq
    fq, fr = divmod(a, b)
    floating = ak == 'f' or bk == 'f'
    qsign = negative(ak, av) != negative(bk, bv)
    rsign = negative(ak, av)
    rows.append('\t'.join([ak, av, bk, bv, expected(tq, floating, qsign), expected(tr, floating, rsign), expected(fq, floating, qsign), expected(fr, floating, rsign)]))
(root/'extended_division.tsv').write_text('\n'.join(rows)+'\n')
values = {0, 1, 2, 3, 4, 5, MAX, MAX - 1}
for bit in range(1, 32):
    square = ((1 << bit) - 1) ** 2
    values.update(n for n in [square - 1, square, square + 1] if 0 <= n <= MAX)
for _ in range(600):
    values.add(rng.randrange(MAX + 1))
sqrt_rows = ['# input sqrt remainder']
for n in sorted(values):
    s = math.isqrt(n)
    sqrt_rows.append(f'{n}\t{s}\t{n-s*s}')
(root/'extended_sqrt.tsv').write_text('\n'.join(sqrt_rows)+'\n')
print(f'{len(rows)-1} division references; {len(sqrt_rows)-1} square-root references')
