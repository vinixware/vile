# Native floating-point arithmetic 351 — rejected performance candidate

Correctness passes, but the mixed numeric IR makes the full suite slower. This candidate is not retained as a performance improvement; a separate integer path is being developed.

Native GC prepared throughput changes **0.903×** versus native350 across all 24 varying-input workloads; arena changes 0.906×. Guile/native GC is 0.243×, so Guile remains 4.11× faster overall. The 1.5× goal remains open.

The varied-input floating-point workload improves 47.8× over the prior native mode and runs 7.9× faster than Guile after preparation. All other cases, fallbacks and losses remain in the aggregate.

The backend transports binary64 values as scalar bits, admits floating literals/captures/arguments/results, and implements mixed integer/real +, -, *, comparisons and bounded integral inexact->exact conversion. Integer operations keep their checked fast path. Mixed comparisons retain exact integer boundaries without rounding the integer first. Arithmetic follows VM fold order; fused multiply/add contraction is disabled. Fractions, large exact conversions, unsupported types and numeric errors replay through the VM. No execution allocation or GC dependency was added.

All 35 focused cases passed ASan/UBSan and Boehm in single processes, including generated libraries. A separate Vile/Scheme frontend case also passed both modes against the exact same runtime sources. Two CLI cases passed and both production collector configurations built. The new matrices compare 1,974 successful native arithmetic/comparison calls against independent VM executions, checking signed-zero bits, NaNs, infinities, subnormals, integer boundaries, sequential rounding and a multiply/add fusion counterexample. Other cases check captured-real mutation/rebinding/GC, fractional and large conversions, nonfinite errors and type validation after false comparisons.

Prior and candidate native variants both use populated isolated caches. All 960 timed native process rows report zero source compilations. Nine measured samples plus one excluded process across five configurations give 1,200 result checks (1,080 measured). Ninety-six separate initial cache-population observations remain in cold.json, outside the medians. Default Apple headers are used consistently; inherited SDK/header overrides are explicitly removed and recorded.

The scaling gate now includes floating-point work: fourteen groups across seven kernels and both collectors. Three repeats compare 4 with 400 invocations; 100× more calls takes 92.2–100.3× longer. Build/test, idle measurement and idle scaling jobs are separate. All use verified snapshots, the shared Mac lock, VJOBS=1, VFLAGS=-no-parallel and MAKEFLAGS=-j1.

Prepared microseconds per checked invocation:

| Workload | Prior arena | New arena | Prior GC | New GC [IQR] | Guile | Guile/new GC |
|---|---:|---:|---:|---:|---:|---:|
| tail-sum-10k | 5.614 | 39.080 | 5.618 | 39.085 [39.083, 39.087] | 33.720 | 0.863× |
| fib-20 | 170.574 | 477.684 | 170.424 | 477.619 [477.352, 480.484] | 310.660 | 0.650× |
| closure-5k | 4.203 | 20.969 | 4.224 | 20.989 [20.988, 20.989] | 15.590 | 0.743× |
| list-3k | 8.038 | 19.458 | 8.660 | 20.084 [20.066, 20.088] | 59.910 | 2.983× |
| flonum-sum-2k | 562.516 | 11.770 | 573.341 | 12.003 [11.998, 12.023] | 95.417 | 7.949× |
| bignum-fib-200 | 61.992 | 61.948 | 61.752 | 61.930 [61.826, 62.048] | 5.417 | 0.087× |
| rational-harmonic-80 | 108.516 | 108.705 | 97.520 | 98.002 [97.410, 98.707] | 48.875 | 0.499× |
| integer-divmod-5k | 17.810 | 33.139 | 18.037 | 33.381 [33.359, 33.407] | 168.667 | 5.053× |
| list-map-1k | 147.735 | 142.348 | 144.320 | 145.179 [145.141, 145.418] | 48.333 | 0.333× |
| list-reverse-2k | 650.991 | 654.648 | 680.662 | 684.224 [683.233, 684.908] | 60.667 | 0.089× |
| vector-update-2k | 837.746 | 835.342 | 860.587 | 868.215 [866.131, 868.445] | 16.167 | 0.019× |
| bytevector-fill-4k | 1334.646 | 1327.585 | 1379.737 | 1384.653 [1381.762, 1388.572] | 86.083 | 0.062× |
| hashtable-count-1k | 593.878 | 592.803 | 586.704 | 590.744 [589.122, 593.325] | 5950.583 | 10.073× |
| string-build-1k | 58.828 | 57.875 | 47.326 | 48.171 [47.499, 48.600] | 42.750 | 0.887× |
| string-scan-4k | 1010.029 | 1024.264 | 1019.694 | 1065.080 [1064.923, 1065.856] | 43.750 | 0.041× |
| unicode-scan-1k | 2243.061 | 2251.401 | 1767.133 | 1786.704 [1782.431, 1789.708] | 11.750 | 0.007× |
| datum-read-write-200 | 1339.606 | 1345.703 | 1558.424 | 1559.060 [1552.256, 1606.849] | 2232.375 | 1.432× |
| closure-mutate-2k | 433.692 | 433.238 | 458.358 | 458.336 [456.078, 464.063] | 8.417 | 0.018× |
| higher-order-2k | 21.258 | 25.703 | 21.664 | 26.112 [25.998, 26.132] | 6.333 | 0.243× |
| callcc-escape-1k | 121.853 | 122.032 | 127.677 | 127.977 [127.279, 129.569] | 6.667 | 0.052× |
| values-consumer-1k | 693.357 | 686.185 | 753.858 | 748.344 [745.902, 753.335] | 4.417 | 0.006× |
| dynamic-wind-200 | 162.487 | 162.375 | 164.493 | 165.374 [164.909, 165.968] | 12.917 | 0.078× |
| goops-dispatch-1k | 771.167 | 773.294 | 795.787 | 789.881 [789.458, 791.606] | 110.500 | 0.140× |
| goops-allocate-200 | 123.021 | 123.408 | 113.188 | 112.754 [112.664, 112.816] | 54.375 | 0.482× |

Median first-call and whole-process milliseconds, with populated caches. Cache misses still pay compilation cost. Whole-process duration includes the full checked batch, setup, warmup and cleanup.

| Workload | Before first | New first | Guile first | Before process | New process | Guile process |
|---|---:|---:|---:|---:|---:|---:|
| tail-sum-10k | 37.496 | 37.261 | 0.045 | 50.570 | 53.309 | 38.743 |
| fib-20 | 37.251 | 37.345 | 0.146 | 66.871 | 99.403 | 67.806 |
| closure-5k | 37.203 | 37.216 | 0.026 | 49.616 | 51.450 | 36.897 |
| list-3k | 37.216 | 37.358 | 0.069 | 50.798 | 52.259 | 41.887 |
| flonum-sum-2k | 0.660 | 37.045 | 0.140 | 21.639 | 49.191 | 37.585 |
| bignum-fib-200 | 37.321 | 37.166 | 0.030 | 50.299 | 50.101 | 35.401 |
| rational-harmonic-80 | 0.229 | 0.232 | 0.097 | 13.336 | 13.326 | 35.884 |
| integer-divmod-5k | 37.078 | 37.104 | 0.197 | 49.653 | 49.587 | 38.261 |
| list-map-1k | 37.239 | 37.255 | 0.136 | 52.243 | 51.983 | 36.849 |
| list-reverse-2k | 38.025 | 37.771 | 0.106 | 61.848 | 61.636 | 36.498 |
| vector-update-2k | 0.962 | 0.972 | 0.048 | 26.566 | 26.655 | 35.625 |
| bytevector-fill-4k | 1.481 | 1.484 | 0.130 | 35.436 | 35.500 | 36.785 |
| hashtable-count-1k | 0.721 | 0.721 | 6.141 | 22.277 | 22.389 | 150.540 |
| string-build-1k | 0.192 | 0.193 | 0.117 | 12.866 | 12.957 | 36.313 |
| string-scan-4k | 1.098 | 1.145 | 0.080 | 29.358 | 30.025 | 36.614 |
| unicode-scan-1k | 1.847 | 1.865 | 0.048 | 42.000 | 42.252 | 35.519 |
| datum-read-write-200 | 2.084 | 2.098 | 3.631 | 33.336 | 33.425 | 68.650 |
| closure-mutate-2k | 0.527 | 0.534 | 0.034 | 19.705 | 19.717 | 35.388 |
| higher-order-2k | 37.391 | 38.111 | 0.028 | 50.100 | 50.514 | 35.408 |
| callcc-escape-1k | 0.211 | 0.213 | 0.042 | 14.033 | 14.041 | 35.396 |
| values-consumer-1k | 38.004 | 37.783 | 0.032 | 62.877 | 62.355 | 35.806 |
| dynamic-wind-200 | 0.272 | 0.271 | 0.038 | 14.897 | 14.967 | 35.615 |
| goops-dispatch-1k | 1.409 | 1.408 | 0.194 | 24.087 | 23.979 | 50.465 |
| goops-allocate-200 | 0.220 | 0.220 | 0.109 | 14.812 | 14.814 | 49.596 |

Prepared regressions above 5%: tail-sum-10k (arena: 6.961× prior time), tail-sum-10k (gc: 6.957× prior time), fib-20 (arena: 2.800× prior time), fib-20 (gc: 2.803× prior time), closure-5k (arena: 4.989× prior time), closure-5k (gc: 4.969× prior time), list-3k (arena: 2.421× prior time), list-3k (gc: 2.319× prior time), integer-divmod-5k (arena: 1.861× prior time), integer-divmod-5k (gc: 1.851× prior time), higher-order-2k (arena: 1.209× prior time), higher-order-2k (gc: 1.205× prior time).

Qualification/build: `vile-resume.jslmq326`. Frontend check: `vile-resume.b8aykilz`. Measurement: `vile-resume.v5lyse8h`. Scaling: `vile-resume.uv509csg`. Raw data, commands, source/compiler/tool/binary hashes, logs, idle evidence and a focused patch are retained in recovery `validation/performance351`. Nine samples support this iteration; the final broad comparison and the performance goal remain outstanding.
