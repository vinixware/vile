# Shared Vile/Guile benchmarks

See [NATIVE.md](../../NATIVE.md) for execution modes and validation rules.
Suite v3 contains 24 workloads in six categories. Each workload accepts seeds
0 through 3, changing its work size or input range. The common batch checks every
result against an independent integer oracle and cycles through all four seeds.
Batch sizes are multiples of four. `expected` is a fixed success marker;
`expected_by_seed` records the actual workload results.

`catalog.py` independently derives the oracles using integer arithmetic and
Python Fraction. `cases.json` records those values, source hashes, batch/warmup
counts and untimed compatibility imports. Fresh mutable state is constructed per
invocation. Read-only list/string inputs and GOOPS declarations are prepared
before timing. The datum case includes parsing, writing and port setup/cleanup.
Seeded loop bounds are computed once per invocation.

Varying inputs prevent the compiler from hoisting repeated identical work out
of a batch. A separate scaling phase compares 4 with 400 calls, three times each,
on both native configurations for the four original kernels, higher-order
calls, integer division and floating-point arithmetic. A total-time ratio below 20 rejects the run. Check this gate again after
compiler changes; oracle success alone does not prove work was repeated.

Unsupported native graphs, fallbacks and losses remain in all summaries.
Native counters count invocations, not the proportion of compiled instructions.
V2 results and [LEGACY-4.md](LEGACY-4.md) are historical and use different inputs;
do not compare their timings as equivalent to v3.

Run each phase as a separate serial Mac job from a hash-verified snapshot while
holding the shared validation lock:

```sh
python3 bench/native/compare.py build
python3 bench/native/compare.py verify
# Once builds/tests finish and the Mac is idle:
python3 bench/native/compare.py scaling
python3 bench/native/compare.py measure
```

Default output is `native-results-v3/`. Use `--output` for a fresh run.
`--samples` defaults to 31 and must match across phases. Completed build jobs,
verification pairs, scaling groups and measured samples are preserved on resume.
Changed sources, tools or binaries reject reuse.

`--native-cache off` is the default and records first-use compilation. For a
separate populated-cache comparison, pass `--native-cache reuse` and a fresh
`--output` to every phase. Verification populates the isolated cache before
measurement. The compiler/header environment and actual cache-hit/compilation
counts are recorded; custom header search paths disable persistent reuse.

Prepared timings exclude setup and first-use compilation. The first call,
whole-process duration, native activity, median, IQR and full range are recorded
separately. Collector variants explicitly collect before timing. Whole-process
time includes the complete batch and is not a standalone startup measurement.
Ratios use Guile/Vile: above 1 means Vile is faster. The geometric mean weights
each workload equally and does not predict arbitrary applications.

| Category | Workloads |
|---|---|
| integer-kernels | `tail-sum-10k`, `fib-20`, `closure-5k`, `list-3k` |
| numeric | `flonum-sum-2k`, `bignum-fib-200`, `rational-harmonic-80`, `integer-divmod-5k` |
| collections | `list-map-1k`, `list-reverse-2k`, `vector-update-2k`, `bytevector-fill-4k`, `hashtable-count-1k` |
| text-ports | `string-build-1k`, `string-scan-4k`, `unicode-scan-1k`, `datum-read-write-200` |
| procedures-control | `closure-mutate-2k`, `higher-order-2k`, `callcc-escape-1k`, `values-consumer-1k`, `dynamic-wind-200` |
| goops | `goops-dispatch-1k`, `goops-allocate-200` |

Additional standard Scheme workloads are in [the R7RS suite](../r7rs/README.md): 56 pinned upstream workloads, with duplicate Fibonacci and integer summation omitted. Their upstream first-use timings and compatibility results remain separate from this suite's prepared comparisons.
