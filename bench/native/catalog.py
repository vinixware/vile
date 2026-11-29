"""Independent seed oracles and common batch source for suite v3."""
from fractions import Fraction
import hashlib

SEEDS = (0, 1, 2, 3)
SCALING_CASES = ('tail-sum-10k', 'fib-20', 'closure-5k', 'list-3k', 'higher-order-2k', 'integer-divmod-5k', 'flonum-sum-2k')


def fibonacci(n):
    a, b = 0, 1
    for _ in range(n):
        a, b = b, a + b
    return a


def squares(n):
    return n * (n + 1) * (2 * n + 1) // 6


def expected_values(name):
    values = []
    for seed in SEEDS:
        if name == 'tail-sum-10k':
            n = 10000 + seed
            value = n * (n + 1) // 2
        elif name == 'fib-20':
            value = fibonacci(20 + seed)
        elif name == 'closure-5k':
            value = 7 * (5000 + seed)
        elif name == 'list-3k':
            n = 3000 + seed
            value = n * (n + 1) // 2
        elif name == 'flonum-sum-2k':
            n = 2000 + 8 * seed
            value = n * (n + 1) // 8
        elif name == 'bignum-fib-200':
            value = fibonacci(200 + seed) % 1000000007
        elif name == 'rational-harmonic-80':
            total = sum((Fraction(1, n) for n in range(1, 81 + seed)), Fraction())
            value = (total.numerator + total.denominator) % 1000000007
        elif name == 'integer-divmod-5k':
            value = sum(n // 7 + n % 7 for n in range(1, 5001 + seed))
        elif name == 'list-map-1k':
            value = squares(1003) - squares(seed)
        elif name == 'list-reverse-2k':
            n = 2003 - seed
            value = 2004 * n * (n + 1) // 2 - squares(n)
        elif name == 'vector-update-2k':
            n = 2000 + seed
            value = n * (n - 1) // 2
        elif name == 'bytevector-fill-4k':
            cells = [0] * (512 + 2 * seed)
            for n in range(4096 + seed):
                cells[n % len(cells)] = n % 256
            value = sum(cells)
        elif name == 'hashtable-count-1k':
            value = 1000 + seed
        elif name == 'string-build-1k':
            value = 8 * (128 + seed) + ord('a')
        elif name == 'string-scan-4k':
            value = (4096 + seed) * ord('a')
        elif name == 'unicode-scan-1k':
            value = (1024 + seed) * ord('λ')
        elif name == 'datum-read-write-200':
            value = (200 + seed) * len('(1 2 (3 4) "abc" #(5 6))')
        elif name in ('closure-mutate-2k', 'callcc-escape-1k', 'goops-allocate-200'):
            base = {'closure-mutate-2k': 2000, 'callcc-escape-1k': 1000, 'goops-allocate-200': 200}[name]
            n = base + seed
            value = n * (n + 1) // 2
        elif name == 'higher-order-2k':
            value = 2 * (2000 + seed)
        elif name == 'values-consumer-1k':
            n = 1000 + seed
            value = n * (n + 2)
        elif name == 'dynamic-wind-200':
            value = 7 * (200 + seed)
        elif name == 'goops-dispatch-1k':
            value = 10 * (1000 + seed)
        else:
            raise ValueError('No independent oracle for ' + name)
        values.append(value)
    assert len(set(values)) == len(SEEDS), (name, values)
    return values


def batch_source(case):
    values = case['expected_by_seed']
    want = str(values[-1])
    for seed in reversed(SEEDS[:-1]):
        want = f'(if (= seed {seed}) {values[seed]} {want})'
    return f'''(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) {case['expected']}
        (if (= (benchmark seed) {want})
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
'''


def validate_catalog(record, root):
    assert record['schema_version'] == 3 and record['seed_values'] == list(SEEDS)
    for case in record['cases']:
        assert case['expected_by_seed'] == expected_values(case['name']), case['name']
        assert case['batch_calls'] >= 4 and case['batch_calls'] % 4 == 0
        assert case['warmup_calls'] == 5
        source = case['definitions'] + '\n' + batch_source(case)
        data = (root / case['source']).read_bytes()
        assert data == source.encode(), case['name']
        assert hashlib.sha256(data).hexdigest() == case['source_sha256'], case['name']


def guile_wrapper(case, root):
    name, expected = case['name'], case['expected']
    count, warmup = case['batch_calls'], case['warmup_calls']
    return case['guile_setup'] + '\n' + (root / case['source']).read_text() + f'''
(use-modules (system vm program))
(unless (program? benchmark) (error "benchmark was not compiled"))
(define first-start (get-internal-real-time))
(define first-value (run-batch 1))
(define first-elapsed (- (get-internal-real-time) first-start))
(unless (= first-value {expected}) (error "first-call oracle failed"))
(unless (= (run-batch {warmup - 1}) {expected}) (error "warmup oracle failed"))
(gc)
(let* ((start (get-internal-real-time))
       (actual (run-batch {count}))
       (elapsed (- (get-internal-real-time) start)))
 (unless (= actual {expected}) (error "benchmark oracle failed"))
 (format #t "{{\\"name\\":\\"{name}\\",\\"elapsed_ns\\":~a,\\"first_call_ns\\":~a,\\"result\\":~a,\\"calls\\":{count},\\"warmup_calls\\":{warmup},\\"warmup_native_hits\\":0,\\"warmup_native_deopts\\":0,\\"native_hits\\":0,\\"native_deopts\\":0}}~%"
  (quotient (* elapsed 1000000000) internal-time-units-per-second)
  (quotient (* first-elapsed 1000000000) internal-time-units-per-second) actual))
'''


def vile_source(case, root):
    return case['vile_setup'] + '\n' + (root / case['source']).read_text()

