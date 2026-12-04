# Runtime benchmarks

Suite v3 compares 24 workloads in the interpreter and optional native backend, each with
arenas and Boehm, against Guile 3 (`guild -O2`, default JIT). The [WM
suite](../wm/README.md) uses the same harness with `--suite wm`.

| Category | Workloads |
|---|---|
| Integer kernels | `tail-sum-10k`, `fib-20`, `closure-5k`, `list-3k` |
| Numeric | `flonum-sum-2k`, `bignum-fib-200`, `rational-harmonic-80`, `integer-divmod-5k` |
| Collections | `list-map-1k`, `list-reverse-2k`, `vector-update-2k`, `bytevector-fill-4k`, `hashtable-count-1k` |
| Text/ports | `string-build-1k`, `string-scan-4k`, `unicode-scan-1k`, `datum-read-write-200` |
| Procedures/control | `closure-mutate-2k`, `higher-order-2k`, `callcc-escape-1k`, `values-consumer-1k`, `dynamic-wind-200` |
| GOOPS | `goops-dispatch-1k`, `goops-allocate-200` |

## Run

Run phases separately from a hash-verified snapshot on the serial validation Mac under
the [shared lock and resource settings](../../docs/development.md#validation-host). Set
`VEXE`, `GUILE`, and `GUILD` if tools are outside `PATH`.

```sh
python3 bench/native/compare.py build
python3 bench/native/compare.py verify
python3 bench/native/compare.py scaling
python3 bench/native/compare.py measure
```

Scaling and measurement require an idle machine after builds/tests finish. Output
defaults to `native-results-v3/`. Use `--output` for another run and keep flags/sample
counts consistent across phases. Default `--samples` is 31. Completed jobs/samples
resume only with matching source, tool, and binary hashes.

`--native-cache off` includes first-use compilation. For populated-cache timing, use
`--native-cache reuse` and a fresh output directory on every phase; verification
populates it. Custom header search paths can disable reuse.

## Timing and checks

Each workload varies inputs across seeds 0–3. The batch cycles all seeds and checks
independent integer oracles from `catalog.py`; `cases.json` records source hashes,
expected values, batches, and compatibility imports. Mutable state is fresh per
invocation. Read-only inputs, declarations, and imports are prepared before timing.
Datum-port work includes parsing and I/O setup. The scaling phase checks that repeated
calls perform proportionate work.

Prepared times exclude setup and first use. Five untimed calls precede each checked
batch. First-call and whole-process duration are separate; process time includes setup,
warmup, the full batch, and cleanup. Collector variants collect before timing. Reports
give median/IQR/range and native activity counters.

Guile/Vile ratios above one favor Vile; geometric means weight workloads equally.
Fallbacks and failed performance trials remain visible. Native invocation counts do not
indicate instruction coverage.

## Results

[RESULTS.md](RESULTS.md) records the v3 baseline. Numbered notes record historical
changes and rejected trials; their tables apply to those snapshots. V2 and
[LEGACY-4.md](LEGACY-4.md) use different inputs. The later combined interpreter/ native
comparison is [BUDGET-401.md](../runtime/BUDGET-401.md). These are separate from the
[R7RS compatibility suite](../r7rs/README.md).
