"""Independent binary64 parsing fixtures; normal V tests need no Python.

Fractions determine expected rounding, including exact midpoints and decimal
perturbations too small for an intermediate floating-point calculation.
"""

from fractions import Fraction
from pathlib import Path
import math
import random
import struct


def bits(value):
    return struct.unpack(">Q", struct.pack(">d", value))[0]


def real(pattern):
    return struct.unpack(">d", struct.pack(">Q", pattern))[0]


def decimal(value):
    negative = value < 0
    value = abs(value)
    denominator = value.denominator
    twos = fives = 0
    while denominator % 2 == 0:
        denominator //= 2
        twos += 1
    while denominator % 5 == 0:
        denominator //= 5
        fives += 1
    assert denominator == 1
    places = max(twos, fives)
    digits = str(value.numerator * 2 ** (places - twos) * 5 ** (places - fives))
    if places:
        digits = digits.zfill(places + 1)
        digits = digits[:-places] + "." + digits[-places:]
    else:
        digits += ".0"
    return ("-" if negative else "") + digits


def generate():
    rng = random.Random(0x56494C45)
    rows = []

    def add(radix, spelling, value):
        try:
            expected = float(value)
        except OverflowError:
            return
        if math.isfinite(expected):
            rows.append((radix, spelling, bits(expected)))

    patterns = [0, 1 << 63, 1, 2, (1 << 52) - 1, 1 << 52,
                0x3FB999999999999A, 0x3FF0000000000000, 0x7FEFFFFFFFFFFFFF]
    while len(patterns) < 137:
        candidate = rng.getrandbits(64)
        if math.isfinite(real(candidate)):
            patterns.append(candidate)
    for pattern in patterns:
        value = real(pattern)
        fraction = Fraction.from_float(value)
        for radix, code in [(2, "b"), (8, "o"), (16, "x")]:
            sign = "-" if pattern >> 63 else ""
            spelling = "#i" + sign + format(abs(fraction.numerator), code)
            if fraction.denominator != 1:
                spelling += "/" + format(fraction.denominator, code)
            rows.append((radix, spelling, pattern))
        rows.append((10, repr(value), pattern))

    # Short inputs exercise the ordinary decimal converter as well as larger
    # inputs that require exact temporary arithmetic.
    for _ in range(600):
        digits = rng.choice([1, 8, 15, 16, 17, 18, 19, 40, 100, 400])
        significand = rng.randrange(10 ** (digits - 1), 10 ** digits)
        if rng.randrange(2):
            significand = -significand
        exponent = rng.randrange(-digits - 330, 310 - digits)
        value = Fraction(significand)
        value = value * 10 ** exponent if exponent >= 0 else value / 10 ** -exponent
        add(10, f"{significand}e{exponent:+d}", value)

    # A decimal far beyond the midpoint's final nonzero place must still
    # distinguish the two adjacent floats; truncating mantissas is insufficient.
    boundaries = [0, 1, 2, 3, (1 << 52) - 1, 1 << 52,
                  0x3FEFFFFFFFFFFFFF, 0x3FF0000000000000, 0x7FEFFFFFFFFFFFFE]
    while len(boundaries) < 57:
        pattern = rng.getrandbits(63)
        if pattern < 0x7FEFFFFFFFFFFFFF:
            boundaries.append(pattern)
    for pattern in boundaries:
        midpoint = (Fraction.from_float(real(pattern)) +
                    Fraction.from_float(real(pattern + 1))) / 2
        denominator = midpoint.denominator
        places = denominator.bit_length() - 1
        epsilon = Fraction(1, 10 ** (places + 8))
        for delta in [-epsilon, Fraction(0), epsilon]:
            for sign in [1, -1]:
                value = sign * (midpoint + delta)
                add(10, decimal(value), value)

    for _ in range(64):
        numerator = rng.getrandbits(768)
        denominator = rng.getrandbits(768) | 1
        if rng.randrange(2):
            numerator = -numerator
        add(10, f"#i{numerator}/{denominator}", Fraction(numerator, denominator))
    for _ in range(32):
        value = rng.getrandbits(rng.randrange(64, 1024))
        if rng.randrange(2):
            value = -value
        add(10, f"#i{value}", Fraction(value))

    target = Path(__file__).with_name("numeric_io.tsv")
    def minimum_digits(pattern):
        mantissa = repr(abs(real(pattern))).split("e")[0]
        digits = mantissa.replace(".", "").lstrip("0").rstrip("0")
        return max(1, len(digits))

    target.write_text("# radix\tspelling\tnearest-IEEE754-bits\tminimum-decimal-digits\n" + "".join(
        f"{radix}\t{text}\t{pattern:016x}\t{minimum_digits(pattern)}\n"
        for radix, text, pattern in rows))
    print(f"Wrote {len(rows)} cases to {target}")


if __name__ == "__main__":
    generate()
