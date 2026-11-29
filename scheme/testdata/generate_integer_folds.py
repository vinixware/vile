"""Generate exact-fold results with Python's arbitrary-precision integers."""
from pathlib import Path
import random

rng = random.Random(733819)
minimum, maximum = -(1 << 63), (1 << 63) - 1
rows = []
for _ in range(150):
    terms = []
    for _ in range(rng.randrange(1, 24)):
        value = rng.choice([maximum, rng.randrange(1, maximum), 1, 2])
        terms += [value, -value]
    terms += [rng.choice([minimum, maximum, 0, 1, -1, 42])]
    rng.shuffle(terms)
    # Preserve the fixture's original spelling; whitespace has no numeric role.
    rows.append(("(+" + " ".join(" " + str(v) for v in terms) + ")", sum(terms)))

    base = rng.choice([minimum, maximum, 0, 1, -1, 42])
    terms = []
    for _ in range(rng.randrange(1, 24)):
        value = rng.choice([maximum, rng.randrange(1, maximum), 1])
        terms += [value, -value]
    rng.shuffle(terms)
    rows.append(("(- " + " ".join(map(str, [base] + terms)) + ")", base - sum(terms)))

    factors = [rng.choice([minimum, maximum, 0, -1, 1, 2, -2])
               for _ in range(rng.randrange(3, 40))]
    product = 1
    for value in factors:
        product *= value
    rows.append(("(* " + " ".join(map(str, factors)) + ")", product))

output = "# Python arbitrary-integer oracle, seed 733819; expression TAB exact result.\n"
output += "\n".join(source + "\t" + str(value)
                    for source, value in rows) + "\n"
Path(__file__).with_name("integer_folds.tsv").write_text(output)
print(f"Generated {len(rows)} exact integer folds")
