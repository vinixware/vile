# Native numeric paths 352

Native GC prepared throughput changes **1.178×** versus native350 across all 24 varying-input workloads; arena changes 1.183×. Guile/native GC is 0.318×, so Guile remains 3.14× faster overall. The 1.5× goal remains open.

The varied-input floating-point workload improves 47.7× over the prior native mode and runs 8.0× faster than Guile after preparation. All other cases, fallbacks and losses remain in the aggregate.

One compiled image contains separate integer and mixed numeric functions. Entry selects from current argument/capture tags, while real literals force the mixed path. Integer-only code keeps proven result tags throughout loops; integer/real transitions stay valid in the same scope. No benchmark names or workload-specific rules influence selection. The backend transports binary64 values as scalar bits, admits floating literals/captures/arguments/results, and implements mixed integer/real +, -, *, comparisons and bounded integral inexact->exact conversion. Integer operations keep their checked fast path. Mixed comparisons retain exact integer boundaries without rounding the integer first. Arithmetic follows VM fold order; fused multiply/add contraction is disabled. Fractions, large exact conversions, unsupported types and numeric errors replay through the VM. No execution allocation or GC dependency was added.

All 36 focused cases passed ASan/UBSan and Boehm in single processes, including generated libraries and both Scheme/Vile frontends. Two CLI cases passed and both production collector configurations built. The new matrices compare 1,974 successful native arithmetic/comparison calls against independent VM executions, checking signed-zero bits, NaNs, infinities, subnormals, integer boundaries, sequential rounding and a multiply/add fusion counterexample. Other cases check captured-real mutation/rebinding/GC, fractional and large conversions, nonfinite errors and type validation after false comparisons.

Prior and candidate native variants both use populated isolated caches. All 960 timed native process rows report zero source compilations. Nine measured samples plus one excluded process across five configurations give 1,200 result checks (1,080 measured). Ninety-six separate initial cache-population observations remain in cold.json, outside the medians. Default Apple headers are used consistently; inherited SDK/header overrides are explicitly removed and recorded.

The scaling gate now includes floating-point work: fourteen groups across seven kernels and both collectors. Three repeats compare 4 with 400 invocations; 100× more calls takes 82.8–100.4× longer. Build/test, idle measurement and idle scaling jobs are separate. All use verified snapshots, the shared Mac lock, VJOBS=1, VFLAGS=-no-parallel and MAKEFLAGS=-j1.

Prepared microseconds per checked invocation:

| Workload | Prior arena | New arena | Prior GC | New GC [IQR] | Guile | Guile/new GC |
|---|---:|---:|---:|---:|---:|---:|
| tail-sum-10k | 5.614 | 5.614 | 5.616 | 5.618 [5.617, 5.623] | 33.690 | 5.997× |
| fib-20 | 170.545 | 170.291 | 170.460 | 170.297 [170.291, 170.469] | 310.630 | 1.824× |
| closure-5k | 4.202 | 4.204 | 4.224 | 4.225 [4.224, 4.227] | 15.590 | 3.690× |
| list-3k | 8.047 | 7.227 | 8.662 | 7.853 [7.845, 7.863] | 60.380 | 7.689× |
| flonum-sum-2k | 561.156 | 11.751 | 573.279 | 12.012 [12.005, 12.017] | 95.750 | 7.971× |
| bignum-fib-200 | 61.842 | 62.048 | 61.719 | 62.033 [62.009, 62.081] | 5.417 | 0.087× |
| rational-harmonic-80 | 109.150 | 109.773 | 97.827 | 97.793 [97.691, 98.627] | 51.375 | 0.525× |
| integer-divmod-5k | 17.810 | 17.823 | 18.048 | 18.091 [18.073, 18.115] | 168.000 | 9.286× |
| list-map-1k | 148.209 | 142.928 | 144.564 | 144.928 [144.792, 145.231] | 48.417 | 0.334× |
| list-reverse-2k | 654.981 | 659.422 | 682.383 | 684.581 [684.112, 685.446] | 61.000 | 0.089× |
| vector-update-2k | 838.904 | 847.890 | 861.161 | 865.599 [864.737, 866.557] | 16.250 | 0.019× |
| bytevector-fill-4k | 1334.517 | 1358.498 | 1379.176 | 1385.844 [1385.227, 1386.655] | 86.083 | 0.062× |
| hashtable-count-1k | 595.636 | 596.391 | 585.929 | 589.381 [588.442, 590.546] | 6012.167 | 10.201× |
| string-build-1k | 57.667 | 58.177 | 47.765 | 47.830 [47.595, 48.111] | 42.750 | 0.894× |
| string-scan-4k | 1010.833 | 1024.188 | 1019.395 | 1066.414 [1066.085, 1081.590] | 43.750 | 0.041× |
| unicode-scan-1k | 2246.863 | 2251.937 | 1763.582 | 1784.073 [1783.512, 1791.214] | 11.750 | 0.007× |
| datum-read-write-200 | 1335.082 | 1326.251 | 1563.022 | 1558.419 [1549.101, 1572.323] | 2261.250 | 1.451× |
| closure-mutate-2k | 432.428 | 432.551 | 460.913 | 461.661 [459.704, 478.493] | 8.417 | 0.018× |
| higher-order-2k | 21.277 | 20.358 | 21.320 | 20.598 [20.580, 20.743] | 6.333 | 0.307× |
| callcc-escape-1k | 121.510 | 122.210 | 127.862 | 128.194 [127.320, 128.584] | 6.667 | 0.052× |
| values-consumer-1k | 692.146 | 654.157 | 751.477 | 745.359 [742.420, 745.933] | 4.417 | 0.006× |
| dynamic-wind-200 | 162.515 | 162.464 | 164.111 | 164.377 [164.127, 164.976] | 12.583 | 0.077× |
| goops-dispatch-1k | 770.966 | 775.383 | 793.721 | 794.931 [792.321, 795.684] | 109.250 | 0.137× |
| goops-allocate-200 | 122.537 | 123.304 | 113.482 | 112.687 [112.455, 113.019] | 54.875 | 0.487× |

Median first-call and whole-process milliseconds, with populated caches. Cache misses still pay compilation cost. Whole-process duration includes the full checked batch, setup, warmup and cleanup.

| Workload | Before first | New first | Guile first | Before process | New process | Guile process |
|---|---:|---:|---:|---:|---:|---:|
| tail-sum-10k | 37.137 | 37.420 | 0.045 | 49.890 | 49.967 | 38.940 |
| fib-20 | 37.249 | 37.359 | 0.147 | 67.634 | 67.644 | 67.748 |
| closure-5k | 37.300 | 37.529 | 0.026 | 49.736 | 50.253 | 36.944 |
| list-3k | 37.231 | 37.881 | 0.069 | 51.666 | 51.990 | 41.807 |
| flonum-sum-2k | 0.663 | 37.285 | 0.140 | 21.638 | 49.464 | 37.105 |
| bignum-fib-200 | 37.385 | 37.427 | 0.030 | 50.602 | 50.647 | 35.390 |
| rational-harmonic-80 | 0.229 | 0.232 | 0.097 | 13.362 | 13.404 | 36.098 |
| integer-divmod-5k | 37.417 | 37.844 | 0.197 | 49.818 | 50.393 | 38.289 |
| list-map-1k | 38.162 | 37.491 | 0.135 | 52.861 | 52.923 | 36.547 |
| list-reverse-2k | 38.164 | 39.001 | 0.106 | 61.662 | 62.435 | 36.616 |
| vector-update-2k | 0.963 | 0.973 | 0.048 | 26.660 | 26.759 | 35.731 |
| bytevector-fill-4k | 1.483 | 1.495 | 0.130 | 35.505 | 35.757 | 36.887 |
| hashtable-count-1k | 0.722 | 0.724 | 6.204 | 22.400 | 22.476 | 151.975 |
| string-build-1k | 0.190 | 0.196 | 0.119 | 12.972 | 12.990 | 36.516 |
| string-scan-4k | 1.098 | 1.150 | 0.080 | 29.244 | 30.246 | 36.181 |
| unicode-scan-1k | 1.843 | 1.867 | 0.048 | 41.956 | 42.387 | 35.698 |
| datum-read-write-200 | 2.099 | 2.105 | 3.664 | 33.487 | 33.556 | 69.369 |
| closure-mutate-2k | 0.529 | 0.535 | 0.033 | 19.698 | 19.824 | 35.491 |
| higher-order-2k | 37.074 | 37.319 | 0.028 | 49.450 | 50.346 | 35.441 |
| callcc-escape-1k | 0.215 | 0.216 | 0.042 | 14.016 | 14.165 | 35.468 |
| values-consumer-1k | 38.353 | 37.741 | 0.032 | 63.315 | 62.069 | 35.478 |
| dynamic-wind-200 | 0.268 | 0.274 | 0.038 | 14.914 | 14.853 | 35.959 |
| goops-dispatch-1k | 1.414 | 1.416 | 0.194 | 24.011 | 24.014 | 50.579 |
| goops-allocate-200 | 0.216 | 0.218 | 0.108 | 14.787 | 14.771 | 49.502 |

Prepared regressions above 5%: none.

Qualification/build: `vile-resume.augicj4b`. Measurement: `vile-resume.2h8bsq76`. Scaling: `vile-resume.gbyzzaxq`. Raw data, commands, source/compiler/tool/binary hashes, logs, idle evidence and a focused patch are retained in recovery `validation/performance352`. Nine samples support this iteration; the final broad comparison and the performance goal remain outstanding.
