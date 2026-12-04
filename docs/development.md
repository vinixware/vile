# Tests and benchmarks

Use the [required V toolchain](../README.md#build-and-run). Follow this checkout's
`AGENTS.md` for validation hosts and resource constraints.

## Validation host

Use hash-verified source snapshots and the toolchain recorded for each run.
Coordinate Mac jobs through the shared validation lock with `VJOBS=1`,
`VFLAGS=-no-parallel`, and `MAKEFLAGS=-j1`. Inspect running jobs and completed
results before resuming an interrupted run. Use the relevant platform for
platform-specific checks.

## Correctness

On the validation host:

```sh
v -cc gcc test .
v -cc gcc test scheme
```

Run assertions-enabled tests without `-prod`; the current compiler strips test
assertions in production builds. Use `-cflags -O3` for optimized C tests.
Standalone production controls must use explicit checks.

Relevant examples include [embedding](../examples/embed/main.v),
[arenas](../examples/arena_host/main.v), [cancellation](../examples/context_host/main.v),
and [usage thresholds](../examples/arena_usage_host/main.v).
The [paired frontend fixtures](../scheme/testdata/frontends/README.md) exercise
Scheme/Vile behavior against shared expected results.

Stored numeric, sorting, enumeration, and Unicode fixtures have independent
generators under `scheme/testdata` and `tools/unicode`. Normal V tests do not
need to regenerate them. Retain upstream notices and provenance when updating
fixtures.

## Benchmarks

Build/test and benchmark in separate jobs. Measure on an idle Mac, use identical
inputs/tools/flags within comparisons, and retain raw samples and hashes.
Do not treat timings across machines as equivalent. Prepared execution,
first-call compilation, process duration, allocation traffic, live memory, and
RSS measure different costs.

| Harness | Purpose |
|---|---|
| [Native/runtime comparison](../bench/native/README.md) | 24 seeded workloads, interpreter/native, arena/GC, Guile |
| [WM suite](../bench/wm/README.md) | Twelve headless configuration/callback workloads |
| [R7RS suite](../bench/r7rs/README.md) | 56 pinned upstream workloads and compatibility checks |
| [Blip runtime comparison](../bench/runtime/README.md) | Four shared integer workloads |
| [Port input](../bench/ports/README.md) / [output](../bench/port_output/README.md) | In-memory port costs |

Historical result notes describe their named snapshots. Rejected trials and
regressions are retained with the measurements.

## Frontend and allocation benchmarks

Build optimized executables on the validation host, then run them separately:

```sh
v -cc gcc -prod -o /tmp/vile-tokenize-bench bench/tokenize.v
v -cc gcc -prod -o /tmp/vile-reader-bench bench/read.v
v -cc gcc -prod -o /tmp/vile-memory-bench bench/memory
```

```sh
/tmp/vile-tokenize-bench 65536
/tmp/vile-reader-bench 65536 15
/tmp/vile-memory-bench 65536 9
/tmp/vile-memory-bench 262144 9 quoted
```

Tokenizer cases compare retained token/spelling collection with span streaming.
Reader cases time parsing and printing separately and validate counts. Its
`arena bytes` excludes source, form IDs, scratch, and allocator metadata.
Boehm memory counters report rounded allocation traffic and collection counts,
not live memory or RSS. Inputs, warmup, and I/O are outside measured sections.
Use `-d vile_scalar` for matching scalar-scanner comparisons.

The Blip frontend launcher accepts approximate bytes, samples, and checkout:

```sh
v run bench/compare_blip.vsh 65536 7 /path/to/blip
```

It checks counts/errors and records revision/flags. Stages do different work:
Vile token collection retains spellings, streaming consumes spans, the Vile
reader builds source-backed nodes, and Blip also converts numbers. This is a
frontend-cost comparison, rather than equal evaluation work.
