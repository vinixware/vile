# Prepared native execution versus Guile3

Intel Mac mini i3-8100B, 3.6 GHz, 8 GiB, macOS 15.7.2; Guile 3.0.10, compiled-O2, default JIT
settings. Same idle machine, serial execution. Source snapshot BO9GKE. 31 rotated
measured process samples per variant after one excluded process warmup. Five untimed
calls then 100 timed calls, explicit result checks under -prod. All 384 process outputs
checked; 372 measured rows. Source, compiler, Guile/dependency and binary hashes guard
the run.

| Workload | Native arena us/call | Native GC us/call | Guile3 us/call | Arena speedup | GC speedup |
|---|---:|---:|---:|---:|---:|
| tail-sum-10k | 14.952 | 14.805 | 33.550 | 2.24x | 2.27x |
| fib-20 | 85.794 | 85.437 | 131.230 | 1.53x | 1.54x |
| closure-5k | 1.981 | 1.832 | 15.440 | 7.79x | 8.43x |
| list-3k | 7.069 | 7.574 | 59.870 | 8.47x | 7.90x |

These are prepared-code results. VM
setup and native compilation are outside the timer. Whole-process medians, including
native compilation, are approximately 0.37–0.39s for these 100-call runs,
versus 0.04–0.06s for Guile. Native mode is opt-in; ordinary CLI execution retains the
interpreter. These figures do not describe cold-process speed or workloads outside this
subset.

The original runner wrote raw samples, flags, and hashes to `native-results/`.
The current harness uses different inputs; see [the suite guide](README.md).

Validation: 19 native cases pass ASan/UBSan (including generated libraries) and Boehm.
CLI coverage includes both syntaxes, limits, stdin/REPL, normal/emergency exits and
per-process tempdir cleanup. Existing CLI tests pass. The normal freestanding
debug/production CLI, embedding and context-host gate passes 240 assertions. One Mac job ran at a time.
