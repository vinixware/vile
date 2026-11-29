# Native integer arithmetic 348 — retained

Native GC Vile is **1.211× faster overall** than backend345 on the same 24 varying-input workloads, using an equally weighted geometric mean. Native arena improves 1.211×. Guile/native GC is 0.265×, so Guile remains **3.77× faster overall**. Native GC wins 7/24 cases. The 1.5× overall goal is not achieved.

The backend admits quotient/remainder/modulo and supports zero/unary/n-ary checked integer arithmetic plus n-ary comparisons. The existing two-argument integer emission remains unchanged. It validates all argument tags before early comparison results, handles INT64_MIN/-1 without C undefined behavior, and replays through the VM for division errors, unsupported types and overflow promotion. No new allocation or GC dependency was added.

All 26 focused cases passed ASan/UBSan (including generated native libraries) and Boehm. New coverage includes 167 native sign/boundary division cases compared against the VM, zero/unary/n-ary operations, numeric promotion, arity/type errors and division by zero. Existing owner/binding/capture/control/cleanup tests still pass.

Nine measured process samples plus one excluded warm process per workload/configuration; all 1,200 result checks passed (1,080 measured rows). Five contemporaneous configurations: prior native arena/GC, new native arena/GC, and Guile 3.0.10 (-O2, default JIT). The unchanged ordinary interpreter variants remain in the separate [suite-v3 baseline](RESULTS.md).

Twelve scaling groups cover the four original kernels, higher-order calls and the division workload in both new native configurations. Three repeats compare 4 versus 400 calls: 100× more calls takes 82.4–102.2× more time. No optimized-away batch is used for the speed claim.

All runs use the same idle Mac mini and verified compiler, immutable source snapshots, a single shared Mac lock, VJOBS=1, VFLAGS=-no-parallel and MAKEFLAGS=-j1. Correctness/build jobs completed before measurement; scaling was a separate idle job. Completed groups are resumable. No subagents or Linux compiler jobs were used.

Prepared microseconds per checked invocation; IQR is inclusive 25th–75th percentile. Guile/new above 1 favors Vile. First-use compilation is excluded here and disclosed below.

| Workload | Prior native GC us | New native arena us | New native GC us [IQR] | Guile us | Guile/new GC |
|---|---:|---:|---:|---:|---:|
| tail-sum-10k | 5.619 | 5.618 | 5.618 [5.617, 5.620] | 33.690 | 5.997× |
| fib-20 | 170.616 | 170.569 | 170.552 [170.522, 170.563] | 311.970 | 1.829× |
| closure-5k | 4.226 | 4.203 | 4.226 [4.225, 4.227] | 15.520 | 3.673× |
| list-3k | 8.576 | 8.059 | 8.568 [8.561, 8.574] | 60.240 | 7.031× |
| flonum-sum-2k | 556.537 | 544.295 | 557.294 [556.657, 557.768] | 96.333 | 0.173× |
| bignum-fib-200 | 58.790 | 61.571 | 58.957 [58.927, 59.015] | 5.417 | 0.092× |
| rational-harmonic-80 | 97.964 | 110.562 | 97.604 [97.372, 97.820] | 49.375 | 0.506× |
| integer-divmod-5k | 1589.992 | 17.840 | 18.111 [18.066, 18.124] | 168.333 | 9.294× |
| list-map-1k | 137.058 | 137.641 | 137.950 [137.717, 138.695] | 48.417 | 0.351× |
| list-reverse-2k | 657.113 | 645.688 | 662.963 [659.451, 664.586] | 61.000 | 0.092× |
| vector-update-2k | 872.486 | 866.905 | 874.221 [873.837, 888.058] | 16.167 | 0.018× |
| bytevector-fill-4k | 1407.873 | 1404.168 | 1408.275 [1407.530, 1416.644] | 86.083 | 0.061× |
| hashtable-count-1k | 592.122 | 612.090 | 595.843 [595.190, 598.448] | 5943.000 | 9.974× |
| string-build-1k | 46.667 | 57.449 | 47.014 [46.542, 47.335] | 43.583 | 0.927× |
| string-scan-4k | 1099.406 | 1083.398 | 1099.367 [1098.528, 1099.978] | 43.750 | 0.040× |
| unicode-scan-1k | 2322.492 | 1935.049 | 2323.943 [2323.314, 2342.818] | 11.750 | 0.005× |
| datum-read-write-200 | 1556.714 | 1368.909 | 1549.958 [1544.952, 1560.595] | 2267.000 | 1.463× |
| closure-mutate-2k | 476.375 | 487.167 | 476.181 [475.350, 476.239] | 8.417 | 0.018× |
| higher-order-2k | 24.869 | 21.229 | 21.722 [21.606, 21.818] | 6.333 | 0.292× |
| callcc-escape-1k | 139.854 | 139.001 | 139.695 [139.166, 140.030] | 6.667 | 0.048× |
| values-consumer-1k | 772.842 | 656.844 | 772.347 [759.849, 787.881] | 4.417 | 0.006× |
| dynamic-wind-200 | 165.498 | 170.253 | 165.508 [164.944, 165.702] | 12.583 | 0.076× |
| goops-dispatch-1k | 788.228 | 783.118 | 791.061 [789.976, 793.116] | 109.125 | 0.138× |
| goops-allocate-200 | 115.386 | 125.874 | 114.815 [114.625, 115.201] | 55.000 | 0.479× |

The division workload improves 87.8× over the prior native mode and 9.3× over Guile after preparation. The first-call cost is substantial: 392.1 ms versus 1.68 ms previously. Whole-process medians are 404.8 ms versus 39.1 ms for Guile. Short-lived runs therefore regress until compilation can be reused; prepared throughput is not an end-to-end latency win.

| Workload | New native GC first ms | Guile first ms | New native GC process ms | Guile process ms |
|---|---:|---:|---:|---:|
| tail-sum-10k | 397.976 | 0.045 | 410.932 | 39.683 |
| fib-20 | 397.825 | 0.147 | 428.081 | 68.729 |
| closure-5k | 400.486 | 0.027 | 413.612 | 37.943 |
| list-3k | 414.133 | 0.069 | 801.528 | 42.579 |
| flonum-sum-2k | 0.648 | 0.141 | 21.299 | 37.569 |
| bignum-fib-200 | 390.329 | 0.030 | 403.641 | 36.094 |
| rational-harmonic-80 | 0.231 | 0.099 | 13.305 | 36.132 |
| integer-divmod-5k | 392.122 | 0.198 | 404.823 | 39.109 |
| list-map-1k | 354.575 | 0.137 | 370.040 | 37.283 |
| list-reverse-2k | 398.993 | 0.107 | 422.699 | 37.331 |
| vector-update-2k | 0.981 | 0.049 | 26.835 | 35.730 |
| bytevector-fill-4k | 1.513 | 0.130 | 36.153 | 36.737 |
| hashtable-count-1k | 0.729 | 6.117 | 22.382 | 150.062 |
| string-build-1k | 0.189 | 0.120 | 12.779 | 36.258 |
| string-scan-4k | 1.178 | 0.080 | 30.601 | 36.909 |
| unicode-scan-1k | 2.391 | 0.049 | 51.579 | 35.674 |
| datum-read-write-200 | 2.084 | 3.652 | 33.249 | 68.704 |
| closure-mutate-2k | 0.553 | 0.034 | 19.996 | 35.623 |
| higher-order-2k | 393.423 | 0.028 | 406.192 | 36.307 |
| callcc-escape-1k | 0.220 | 0.042 | 14.228 | 35.977 |
| values-consumer-1k | 355.723 | 0.033 | 380.855 | 36.586 |
| dynamic-wind-200 | 0.272 | 0.039 | 14.879 | 35.805 |
| goops-dispatch-1k | 1.436 | 0.195 | 23.972 | 50.520 |
| goops-allocate-200 | 0.223 | 0.109 | 14.771 | 50.464 |

Qualification/build snapshot: `vile-resume.kbyve6wv`. Timing snapshot: `vile-resume.509qjv64`. Scaling snapshot: `vile-resume.4_n0bruc`. Exact source/compiler/binary hashes, raw rows, build commands, regression logs, idle records and the focused patch are archived in recovery `validation/performance348`. Nine samples support this step; completion requires broader final verification and the full declared comparison.
