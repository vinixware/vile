# Staged captures: entry-cost trial (361)

The cost check was verified by 85 fresh sanitizer cases and 85 Boehm cases. Both CLI functions, default budget test and production collector builds passed. All 1,800 comparison rows, 144 population observations and 22 scaling groups passed. All native timing/scaling processes compiled zero sources.

This trial is not the retained final version: subsequent independent regressions exposed a read-only capture-alias bug when an unrelated cell was writable. Both scalar and vector cases fail on this snapshot. The fix separates read-only providers by lexical selector; new 87-case qualification is in progress. The initial cost fix did restore dynamic-wind, and all data remain archived.

| Workload | 360 GC ms | Trial GC ms | Guile ms | GC gain vs360 | Arena gain vs360 |
|---|---:|---:|---:|---:|---:|
| wm-callback-chain | 0.6067 | 0.6100 | 0.6368 | 0.995× | 1.003× |
| wm-event-dispatch | 1.4100 | 1.4127 | 0.2185 | 0.998× | 0.999× |
| wm-focus-cycle | 3.4650 | 3.4483 | 0.3777 | 1.005× | 1.008× |
| wm-tiling-layout | 0.5672 | 0.5666 | 0.1090 | 1.001× | 0.995× |
| wm-workspace-move | 1.2197 | 1.2178 | 0.1745 | 1.002× | 1.002× |
| wm-keybindings | 4.4147 | 4.3857 | 0.2800 | 1.007× | 1.003× |
| wm-hooks | 2.6579 | 2.3859 | 0.3545 | 1.114× | 1.121× |
| wm-lifecycle | 1.2583 | 1.2644 | 0.1283 | 0.995× | 0.996× |
| wm-macro-config | 4.5030 | 4.5436 | 5.2630 | 0.991× | 0.997× |
| wm-config-load-tree | 5.1017 | 5.1120 | 8.9718 | 0.998× | 1.006× |
| wm-reload-live | 5.6407 | 5.6652 | 8.1195 | 0.996× | 1.004× |
| wm-session-replay | 5.7290 | 5.6870 | 8.3200 | 1.007× | 0.997× |
| tail-sum-10k | 0.0056 | 0.0056 | 0.0337 | 1.000× | 1.000× |
| fib-20 | 0.1727 | 0.1705 | 0.3108 | 1.013× | 1.002× |
| closure-5k | 0.0028 | 0.0028 | 0.0156 | 1.000× | 0.999× |
| list-3k | 0.0073 | 0.0073 | 0.0604 | 0.998× | 1.000× |
| flonum-sum-2k | 0.0057 | 0.0057 | 0.0962 | 1.002× | 1.008× |
| bignum-fib-200 | 0.0619 | 0.0620 | 0.0055 | 0.999× | 0.996× |
| rational-harmonic-80 | 0.0979 | 0.0972 | 0.0511 | 1.007× | 0.993× |
| integer-divmod-5k | 0.0124 | 0.0124 | 0.1685 | 1.002× | 1.000× |
| list-map-1k | 0.1298 | 0.1339 | 0.0484 | 0.969× | 0.980× |
| list-reverse-2k | 0.6844 | 0.6757 | 0.0606 | 1.013× | 1.007× |
| vector-update-2k | 0.0710 | 0.0709 | 0.0163 | 1.002× | 1.017× |
| bytevector-fill-4k | 1.0253 | 1.0215 | 0.0862 | 1.004× | 1.011× |
| hashtable-count-1k | 0.4880 | 0.4846 | 5.9510 | 1.007× | 1.004× |
| string-build-1k | 0.0496 | 0.0486 | 0.0431 | 1.022× | 0.997× |
| string-scan-4k | 1.0207 | 1.0391 | 0.0438 | 0.982× | 1.001× |
| unicode-scan-1k | 0.2698 | 0.2750 | 0.0118 | 0.981× | 0.989× |
| datum-read-write-200 | 1.5874 | 1.5607 | 2.2750 | 1.017× | 0.991× |
| closure-mutate-2k | 0.4493 | 0.0030 | 0.0084 | 149.494× | 169.428× |
| higher-order-2k | 0.0038 | 0.0038 | 0.0063 | 1.003× | 0.992× |
| callcc-escape-1k | 0.1276 | 0.1254 | 0.0067 | 1.018× | 1.019× |
| values-consumer-1k | 0.7299 | 0.7266 | 0.0044 | 1.005× | 0.996× |
| dynamic-wind-200 | 0.1605 | 0.1592 | 0.0126 | 1.008× | 1.003× |
| goops-dispatch-1k | 0.7873 | 0.7838 | 0.1105 | 1.004× | 1.020× |
| goops-allocate-200 | 0.1130 | 0.1131 | 0.0546 | 1.000× | 1.000× |
