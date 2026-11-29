"""Regenerate the independent mixed-number comparison oracle; V tests need no Python."""

from fractions import Fraction
from pathlib import Path
import math
import random
import struct


def generate() -> str:
    rng = random.Random(0x52355253434D50)
    cases = []

    def add(n: int, d: int, x: float) -> None:
        if not math.isfinite(x):
            return
        exact = Fraction(n, d)
        binary = Fraction.from_float(x)
        order = (exact > binary) - (exact < binary)
        bits = struct.unpack(">Q", struct.pack(">d", x))[0]
        nearest = struct.unpack(">Q", struct.pack(">d", float(exact)))[0]
        cases.append(f"{n}\t{d}\t{bits:016x}\t{order}\t{nearest:016x}")

    boundaries = [
        (0, 1), (1, 1), (-1, 1), (1, 10), (-1, 10), (1, 3), (-1, 3),
        (2**53 + 1, 1), (-(2**53 + 1), 1), (2**63 - 1, 1), (-2**63, 1),
        (1, 2**63 - 1), (-1, 2**63 - 1), (2**63 - 1, 2**63 - 2),
    ]
    for n, d in boundaries:
        x = float(Fraction(n, d))
        for y in [x, math.nextafter(x, math.inf), math.nextafter(x, -math.inf),
                  0.0, -0.0, 5e-324, -5e-324, 1e300, -1e300]:
            add(n, d, y)
    for _ in range(400):
        n = rng.randrange(-2**63, 2**63)
        d = rng.randrange(1, 2**63)
        x = float(Fraction(n, d))
        for y in [x, math.nextafter(x, math.inf), math.nextafter(x, -math.inf)]:
            add(n, d, y)
    for _ in range(256):
        n = rng.randrange(-2**63, 2**63)
        d = rng.randrange(1, 2**63)
        x = struct.unpack(">d", struct.pack(">Q", rng.getrandbits(64)))[0]
        add(n, d, x)
    return "# numerator\tdenominator\tIEEE754-bits\texact-order\tnearest-bits\n" + "\n".join(cases) + "\n"


if __name__ == "__main__":
    Path(__file__).with_name("mixed_numbers.tsv").write_text(generate())
