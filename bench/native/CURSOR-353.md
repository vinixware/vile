# String character cursor 353

Native GC prepared throughput changes **1.092×** versus numeric352 across all 24 varying-input workloads; arena changes 1.082×. Guile/native GC is 0.347×, so Guile remains 2.88× faster overall. The 1.5× goal remains open.

The sequential Unicode workload improves 6.64× with GC. It continues to run in the interpreter. All other cases and losses remain in the aggregate.

StringData now retains one numeric character/byte position and the existing mutation revision. A forward lookup reuses that boundary; earlier indices still scan from the beginning. ASCII access retains its direct path, and the end position uses known byte length. This does not provide constant-time random indexing. Two atomic u64 fields keep immutable-string readers from racing or mixing index/offset pairs. Existing revision increments invalidate edited strings, including in-place edits that preserve total byte count. No per-operation allocation or GC dependency was added. Each string object gains 16 bytes of metadata.

All 52 relevant cases passed ASan/UBSan and Boehm. New cases cover mixed-width and NUL boundaries, reverse/random lookup correctness, invalid indices, both frontends, in-place and byte-width-changing mutations, input into existing strings, owned snapshots, allocation-free lookup and two concurrent immutable readers. Existing sequence, Unicode, port, continuation and scratch-failure cases also pass. Both production collector variants built.

Prior and candidate native versions use populated isolated caches. All 960 timed native process rows report zero source compilations. Nine measured samples plus one excluded process across five configurations give 1,200 result checks (1,080 measured). Ninety-six separate initial cache observations are retained in cold.json. Default Apple headers are used consistently; inherited SDK/header overrides are removed and recorded.

The native emitter, C runtime, ABI, bridge and cache sources are byte-identical to numeric352; hashes are retained in unchanged-native.json. Its separately verified fourteen scaling groups remain applicable to the generated kernels. Builds/tests and idle measurements run separately under the shared Mac lock with VJOBS=1, VFLAGS=-no-parallel and MAKEFLAGS=-j1.

Prepared microseconds per checked invocation:

| Workload | Prior arena | New arena | Prior GC | New GC [IQR] | Guile | Guile/new GC |
|---|---:|---:|---:|---:|---:|---:|
| tail-sum-10k | 5.615 | 5.616 | 5.620 | 5.619 [5.617, 5.622] | 33.630 | 5.986× |
| fib-20 | 170.285 | 170.265 | 170.279 | 170.324 [170.248, 170.476] | 311.150 | 1.827× |
| closure-5k | 4.204 | 4.205 | 4.229 | 4.226 [4.225, 4.231] | 15.590 | 3.689× |
| list-3k | 7.247 | 7.245 | 7.838 | 7.857 [7.841, 7.860] | 60.210 | 7.663× |
| flonum-sum-2k | 11.776 | 11.762 | 12.020 | 12.056 [12.034, 12.075] | 95.917 | 7.956× |
| bignum-fib-200 | 61.911 | 62.903 | 62.152 | 61.129 [61.106, 61.245] | 5.417 | 0.089× |
| rational-harmonic-80 | 108.724 | 109.078 | 98.193 | 97.620 [97.542, 98.200] | 49.375 | 0.506× |
| integer-divmod-5k | 17.861 | 17.853 | 18.093 | 18.135 [18.123, 18.171] | 168.000 | 9.264× |
| list-map-1k | 142.745 | 141.997 | 145.341 | 146.131 [145.540, 146.270] | 48.667 | 0.333× |
| list-reverse-2k | 655.737 | 676.382 | 681.057 | 664.300 [654.383, 664.751] | 60.667 | 0.091× |
| vector-update-2k | 848.685 | 855.057 | 865.712 | 840.299 [839.945, 852.547] | 16.167 | 0.019× |
| bytevector-fill-4k | 1358.511 | 1354.312 | 1388.240 | 1330.499 [1329.300, 1331.266] | 86.083 | 0.065× |
| hashtable-count-1k | 596.187 | 605.663 | 588.212 | 577.448 [575.503, 577.831] | 5963.000 | 10.326× |
| string-build-1k | 58.075 | 60.111 | 47.693 | 50.227 [50.066, 50.632] | 42.750 | 0.851× |
| string-scan-4k | 1023.948 | 1054.062 | 1066.721 | 1003.827 [1003.375, 1004.935] | 43.750 | 0.044× |
| unicode-scan-1k | 2246.601 | 278.146 | 1782.024 | 268.296 [268.172, 268.468] | 11.750 | 0.044× |
| datum-read-write-200 | 1342.814 | 1352.459 | 1554.931 | 1599.630 [1580.977, 1658.087] | 2264.000 | 1.415× |
| closure-mutate-2k | 431.624 | 435.438 | 459.460 | 434.612 [434.055, 435.300] | 8.417 | 0.019× |
| higher-order-2k | 20.440 | 20.395 | 20.638 | 20.757 [20.698, 20.832] | 6.417 | 0.309× |
| callcc-escape-1k | 121.353 | 125.495 | 128.374 | 124.555 [124.201, 125.361] | 6.667 | 0.054× |
| values-consumer-1k | 648.597 | 652.397 | 746.071 | 736.439 [732.298, 741.717] | 4.417 | 0.006× |
| dynamic-wind-200 | 162.887 | 165.389 | 165.001 | 161.007 [160.790, 161.066] | 12.583 | 0.078× |
| goops-dispatch-1k | 774.365 | 771.217 | 791.164 | 789.962 [788.292, 792.936] | 109.500 | 0.139× |
| goops-allocate-200 | 123.460 | 123.841 | 113.004 | 112.625 [112.580, 112.899] | 54.500 | 0.484× |

Median first-call and whole-process milliseconds, with populated caches. Whole process includes the full checked batch, setup, warmup and cleanup.

| Workload | Before first | New first | Guile first | Before process | New process | Guile process |
|---|---:|---:|---:|---:|---:|---:|
| tail-sum-10k | 37.554 | 37.594 | 0.045 | 50.432 | 50.293 | 38.962 |
| fib-20 | 37.958 | 37.989 | 0.147 | 67.855 | 67.982 | 68.226 |
| closure-5k | 38.210 | 38.512 | 0.027 | 50.734 | 51.010 | 37.002 |
| list-3k | 37.863 | 38.392 | 0.068 | 51.669 | 52.245 | 41.855 |
| flonum-sum-2k | 37.465 | 37.390 | 0.141 | 50.173 | 49.673 | 37.223 |
| bignum-fib-200 | 37.396 | 37.877 | 0.030 | 50.588 | 50.929 | 35.583 |
| rational-harmonic-80 | 0.232 | 0.231 | 0.098 | 13.378 | 13.376 | 36.714 |
| integer-divmod-5k | 38.025 | 38.096 | 0.196 | 50.638 | 50.468 | 38.340 |
| list-map-1k | 37.734 | 37.800 | 0.136 | 52.918 | 52.544 | 37.113 |
| list-reverse-2k | 38.644 | 38.770 | 0.107 | 62.496 | 61.895 | 36.557 |
| vector-update-2k | 0.970 | 0.948 | 0.048 | 26.738 | 26.384 | 35.752 |
| bytevector-fill-4k | 1.498 | 1.441 | 0.130 | 35.637 | 34.671 | 37.011 |
| hashtable-count-1k | 0.729 | 0.715 | 6.133 | 22.488 | 22.245 | 150.376 |
| string-build-1k | 0.191 | 0.190 | 0.116 | 13.092 | 12.976 | 36.436 |
| string-scan-4k | 1.148 | 1.090 | 0.080 | 30.083 | 29.065 | 37.055 |
| unicode-scan-1k | 1.866 | 0.354 | 0.049 | 42.425 | 16.507 | 35.728 |
| datum-read-write-200 | 2.114 | 2.132 | 3.621 | 33.740 | 33.950 | 69.145 |
| closure-mutate-2k | 0.534 | 0.515 | 0.034 | 19.748 | 19.343 | 35.606 |
| higher-order-2k | 37.315 | 37.524 | 0.028 | 49.875 | 50.224 | 35.619 |
| callcc-escape-1k | 0.213 | 0.208 | 0.043 | 14.099 | 14.049 | 35.615 |
| values-consumer-1k | 38.346 | 38.525 | 0.033 | 62.625 | 63.089 | 35.638 |
| dynamic-wind-200 | 0.277 | 0.275 | 0.038 | 15.098 | 14.891 | 36.521 |
| goops-dispatch-1k | 1.424 | 1.427 | 0.195 | 24.113 | 24.050 | 50.941 |
| goops-allocate-200 | 0.223 | 0.220 | 0.110 | 14.874 | 14.881 | 49.761 |

Prepared regressions above 5%: string-build-1k (gc: 1.053× prior time).

Qualification: `vile-resume.9hkbn8vn`. Build: `vile-resume.0o6fjtzx`. Measurement: `vile-resume.8wo1rs6a`. Raw rows, commands, source/compiler/tool/binary hashes, logs, idle evidence and a focused patch are retained in recovery `validation/performance353`. Nine samples support this iteration; the final broad comparison and the performance goal remain outstanding.
