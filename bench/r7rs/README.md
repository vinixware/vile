# R7RS workloads

This optional suite imports 56 workloads from
[ecraven/r7rs-benchmarks](https://github.com/ecraven/r7rs-benchmarks/tree/85f6acdc4cc4e2b857f307ba56bd0ba931dcccd1/src)
at `85f6acdc4cc4e2b857f307ba56bd0ba931dcccd1`. Workloads, `hide`, problem sizes,
fixtures, and predicates are unmodified. Import from the repository root:

```sh
git clone https://github.com/ecraven/r7rs-benchmarks.git ../r7rs-benchmarks
git -C ../r7rs-benchmarks checkout --detach 85f6acdc4cc4e2b857f307ba56bd0ba931dcccd1
python3 bench/r7rs/import_upstream.py ../r7rs-benchmarks
```

The importer retains notices and records hashes under `upstream/`. `fib` and `sum` are
omitted as duplicates of existing exact-integer kernels. `fibfp`, `fibc`, and `sumfp`
remain. The unfinished `read0` is included and labelled. [cases.json](cases.json)
records inclusions/omissions.

```sh
python3 bench/r7rs/compare.py list
python3 bench/r7rs/test_catalog.py
```

## Run

Use a hash-verified snapshot, verified `VEXE` / `GUILE` / `GUILD`, and the [Mac
validation rules](../../docs/development.md#validation-host). The runner's default cache
lock differs from the project lock: pass `--lock-file
/Users/meow/Projects/vile/.validation-local/mac-validation.lock` to each phase, or
`--lock-held` when the parent launcher already owns it.

```sh
python3 bench/r7rs/compare.py build --output r7rs-results-v1 --lock-held
python3 bench/r7rs/compare.py verify --output r7rs-results-v1 --iterations 1 --lock-held
python3 bench/r7rs/compare.py measure --output r7rs-results-v1 --samples 9 --lock-held
python3 bench/r7rs/compare.py report --output r7rs-results-v1 --lock-held
```

Run phases separately. `--lock-held` requires the caller to hold the shared lock. The
runner checks `SHA256SUMS` before/after phases and resumes completed observations.
`--cases ack array1` selects workloads. `--iterations 1` changes only repetitions,
preserving problem sizes/results (including `mperm`'s `M`).

Variants are interpreted GC, native GC, and Guile 3 with upstream prelude and `guild
-O2`/default JIT. Each process receives private fixture/output directories. Copies can
warm filesystem caches. Both runtimes collect before the benchmark. Upstream timing
includes first-use native compilation; native cache is off. These timings cannot be
merged with prepared v3 results.

Default limits are 300 seconds, 1,024 MiB sampled process-tree RSS, and 64 MiB output.
RSS sampling is every 200 ms and may miss peaks/count shared pages more than once.
Measurements wait for 90% idle CPU. Timeout/memory termination targets only the runner's
process group. `INCORRECT`, missing/malformed results, and internal failure diagnostics
fail validation even with a zero exit status.

## Recorded check

[COMPATIBILITY.md](COMPATIBILITY.md) records 134 passes, 31 resource-limit stops, and
three `read0` failures across 168 runs with one repetition, 30 seconds, and 1,024 MiB. A
separate three-workload smoke passed 27 runs. Neither establishes a full-suite speed
comparison; upstream predicates vary in strength.
