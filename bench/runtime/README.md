# Runtime comparison with Blip

From the repository root on the [validation
host](../../docs/development.md#validation-host):

```sh
v -cc gcc run bench/compare_runtime.vsh 9 /path/to/blip
```

The launcher builds both runtimes into one production executable using the current V
compiler and Blip working tree. It records that checkout/revision and changes neither
runtime. Blip imports resolve through its `vlib` directory.

Four shared workloads cover tail sum to 10,000, Fibonacci(20), a captured adder in a
5,000-iteration loop, and construction/traversal of 3,000 pairs.

`call` prepares definitions before timing direct host calls. `eval` times parsing,
definitions, and invocation together. Both exclude VM construction, result checks,
printing, and build time. Every sample uses a fresh VM and collects before the timer;
execution allocation/GC counts. One warmup precedes alternating measured samples.
Results are medians, with explicit integer checks under `-prod`. Step/frame limits are
enabled, though engines count transitions differently.

[Historical measurements](RESULTS-BLIP.md) include toolchain adaptations and timing
boundaries. Numbered notes in this directory instead record interpreter/native changes
measured against Guile; [401](BUDGET-401.md) is the later combined record. Neither
comparison predicts performance outside its measured workload set.
