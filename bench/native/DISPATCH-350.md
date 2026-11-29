# Native rejection dispatch 350

Native GC prepared throughput changes **1.018×** versus native349 across all 24 varying-input workloads; arena changes 1.022×. Guile/native GC is 0.270×, so Guile remains 3.71× faster overall. The 1.5× goal remains open.

The profile of the mutable-closure case put roughly 15% of samples in native admission, allocator TLS and fixed-array access, although those procedures eventually fall back. A scope now checks its existing rejected-function list before argument conversion or native eligibility checks. Actual native execution still passes the original owner, binding, capture, control and argument guards. Generated C, ABI, primitive admission and image format are unchanged. No allocations or GC dependencies were added.

The existing 31 cases passed ASan/UBSan, including generated libraries, and Boehm in single processes. Both CLI cases passed and both production collector configurations built. This reordering adds no new accepted language behavior; existing owner/control/binding/error/fallback regressions exercise the affected entry path.

Both prior and candidate native versions use populated isolated caches. All 960 timed native process rows report zero source compilations. Nine measured samples plus one excluded process across five configurations give 1,200 result checks (1,080 measured). Ninety-six separate initial cache-population observations are retained in cold.json, outside those medians. Default Apple headers are used for every native version; inherited SDK/header overrides are explicitly removed and recorded.

All cases and regressions remain in the geometric mean. The unchanged C emitter/runtime and compiler retain the separately verified 349 scaling result: twelve groups, 100× calls taking 83.0–99.9× time. Build/test and idle measurement jobs are separate; each uses verified snapshots, the shared Mac lock, VJOBS=1, VFLAGS=-no-parallel and MAKEFLAGS=-j1.

Prepared microseconds per checked invocation:

| Workload | Prior arena | New arena | Prior GC | New GC [IQR] | Guile | Guile/new GC |
|---|---:|---:|---:|---:|---:|---:|
| tail-sum-10k | 5.612 | 5.614 | 5.615 | 5.615 [5.615, 5.618] | 33.680 | 5.998× |
| fib-20 | 170.500 | 170.439 | 170.507 | 170.478 [170.461, 170.525] | 310.960 | 1.824× |
| closure-5k | 4.202 | 4.202 | 4.224 | 4.225 [4.222, 4.226] | 15.540 | 3.678× |
| list-3k | 7.949 | 8.054 | 8.557 | 8.671 [8.666, 8.676] | 60.060 | 6.927× |
| flonum-sum-2k | 555.514 | 561.831 | 567.397 | 573.269 [573.118, 573.797] | 95.500 | 0.167× |
| bignum-fib-200 | 61.432 | 61.643 | 61.324 | 61.871 [61.752, 62.030] | 5.417 | 0.088× |
| rational-harmonic-80 | 109.688 | 108.971 | 98.114 | 97.475 [97.055, 97.657] | 49.375 | 0.507× |
| integer-divmod-5k | 17.807 | 17.804 | 18.072 | 18.045 [18.031, 18.067] | 168.083 | 9.315× |
| list-map-1k | 135.628 | 147.766 | 138.356 | 144.192 [143.935, 144.746] | 48.417 | 0.336× |
| list-reverse-2k | 659.319 | 652.780 | 687.360 | 682.160 [680.742, 683.912] | 61.000 | 0.089× |
| vector-update-2k | 883.170 | 838.223 | 891.251 | 861.085 [860.327, 862.438] | 16.167 | 0.019× |
| bytevector-fill-4k | 1421.114 | 1335.583 | 1437.963 | 1383.798 [1377.477, 1405.263] | 86.083 | 0.062× |
| hashtable-count-1k | 613.062 | 593.897 | 605.105 | 586.403 [585.926, 586.885] | 6016.833 | 10.261× |
| string-build-1k | 57.309 | 58.063 | 47.376 | 47.678 [47.587, 48.340] | 43.750 | 0.918× |
| string-scan-4k | 1101.247 | 1011.597 | 1133.744 | 1018.686 [1017.134, 1021.180] | 43.750 | 0.043× |
| unicode-scan-1k | 2274.371 | 2243.424 | 1798.522 | 1770.498 [1762.627, 1795.562] | 11.750 | 0.007× |
| datum-read-write-200 | 1335.182 | 1345.416 | 1563.644 | 1556.455 [1549.811, 1630.639] | 2267.375 | 1.457× |
| closure-mutate-2k | 492.608 | 432.561 | 509.373 | 457.321 [454.096, 459.317] | 8.417 | 0.018× |
| higher-order-2k | 21.667 | 21.360 | 21.470 | 21.400 [21.233, 21.721] | 6.417 | 0.300× |
| callcc-escape-1k | 142.425 | 122.059 | 143.367 | 128.778 [128.618, 129.085] | 6.667 | 0.052× |
| values-consumer-1k | 700.672 | 692.632 | 758.812 | 773.131 [761.973, 789.856] | 4.417 | 0.006× |
| dynamic-wind-200 | 170.925 | 162.381 | 170.487 | 164.959 [164.362, 165.083] | 12.667 | 0.077× |
| goops-dispatch-1k | 785.869 | 774.071 | 802.962 | 796.863 [792.378, 803.690] | 110.375 | 0.139× |
| goops-allocate-200 | 126.044 | 123.965 | 116.642 | 113.972 [113.388, 114.864] | 54.875 | 0.481× |

Median first-call and whole-process milliseconds, with populated caches:

| Workload | Before first | New first | Guile first | Before process | New process | Guile process |
|---|---:|---:|---:|---:|---:|---:|
| tail-sum-10k | 38.091 | 37.927 | 0.045 | 51.132 | 50.493 | 39.053 |
| fib-20 | 37.675 | 38.013 | 0.146 | 67.692 | 67.728 | 68.071 |
| closure-5k | 37.489 | 38.361 | 0.026 | 50.172 | 50.855 | 37.175 |
| list-3k | 37.446 | 37.646 | 0.068 | 51.208 | 51.735 | 41.828 |
| flonum-sum-2k | 0.659 | 0.659 | 0.141 | 21.690 | 21.671 | 37.202 |
| bignum-fib-200 | 37.735 | 37.912 | 0.030 | 50.931 | 50.907 | 35.703 |
| rational-harmonic-80 | 0.235 | 0.231 | 0.099 | 13.367 | 13.421 | 36.206 |
| integer-divmod-5k | 37.969 | 38.110 | 0.197 | 50.266 | 50.449 | 38.369 |
| list-map-1k | 38.103 | 38.331 | 0.137 | 52.886 | 53.039 | 36.352 |
| list-reverse-2k | 38.180 | 38.490 | 0.108 | 62.099 | 61.989 | 36.714 |
| vector-update-2k | 0.993 | 0.960 | 0.048 | 27.226 | 26.681 | 35.911 |
| bytevector-fill-4k | 1.541 | 1.476 | 0.130 | 36.480 | 35.586 | 37.026 |
| hashtable-count-1k | 0.740 | 0.721 | 6.175 | 22.779 | 22.429 | 151.209 |
| string-build-1k | 0.191 | 0.187 | 0.117 | 13.052 | 12.966 | 36.688 |
| string-scan-4k | 1.212 | 1.101 | 0.080 | 31.674 | 29.395 | 36.329 |
| unicode-scan-1k | 1.878 | 1.844 | 0.049 | 42.602 | 42.220 | 35.680 |
| datum-read-write-200 | 2.130 | 2.085 | 3.640 | 33.648 | 33.413 | 68.861 |
| closure-mutate-2k | 0.587 | 0.528 | 0.034 | 20.928 | 19.779 | 35.637 |
| higher-order-2k | 37.497 | 38.021 | 0.027 | 50.383 | 50.564 | 35.602 |
| callcc-escape-1k | 0.225 | 0.211 | 0.041 | 14.407 | 14.157 | 35.604 |
| values-consumer-1k | 38.528 | 38.235 | 0.033 | 63.493 | 63.129 | 35.666 |
| dynamic-wind-200 | 0.276 | 0.273 | 0.038 | 15.115 | 15.058 | 35.824 |
| goops-dispatch-1k | 1.429 | 1.422 | 0.194 | 24.231 | 24.467 | 50.951 |
| goops-allocate-200 | 0.224 | 0.222 | 0.108 | 14.927 | 14.993 | 49.674 |

Prepared regressions above 5%: list-map-1k (arena: 1.089× prior time).

Qualification/build: `vile-resume.l8dmfi9r`. Measurement: `vile-resume.5krx4s4a`. Raw data, exact commands, source/tool/binary hashes, profiles, logs, idle evidence and a focused patch are retained in recovery `validation/performance350` and `validation/performance350-profile`. Nine samples support this iteration; the final broad comparison remains outstanding.
