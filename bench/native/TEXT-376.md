# Native text reads (376)

Native graphs accept borrowed strings/characters for reads and synchronous returns. They
reuse the VM Unicode decoder, revision cursor, and full-width indexes. String literals
in function bodies and string publication into vectors retain VM execution. Ordinary
interpretation remains at [375](../runtime/EQUALITY-375.md).

Both collectors were compared against retained 375 and Guile 3.0.10 on the same idle
Intel Mac mini, using all 24 runtime and 12 mock-WM workloads. Fixtures, four-input
oracles, batch counts, five warmups and frozen guild-O2/default-JIT Guile wrappers are
unchanged. Ten fresh processes per workload/configuration give nine retained samples
after excluding sample zero. All 1,800 results pass their oracles. A separate job
populated all 144 cold cache entries; all native comparison warmups and measurements
compiled zero sources. All 32 scaling groups pass 4 versus 400 calls with three repeats
and at least 20x elapsed-time growth. Builds, tests, cache population and timings ran
serially from hash-verified snapshots.

| Suite | GC gain vs375 | Arena gain vs375 | Guile/Vile GC | Guile/Vile arena |
|---|---:|---:|---:|---:|
| wm | 0.979x | 0.977x | 0.551x | 0.544x |
| runtime | 1.167x | 1.160x | 1.166x | 1.193x |
| all36 | 1.101x | 1.096x | 0.909x | 0.918x |

Regressions above 5%: wm/wm-callback-chain (gc, 1.059x elapsed); wm/wm-callback-chain
(arena, 1.065x elapsed); wm/wm-focus-cycle (gc, 1.057x elapsed); wm/wm-focus-cycle
(arena, 1.065x elapsed); wm/wm-tiling-layout (gc, 1.075x elapsed); wm/wm-tiling-layout
(arena, 1.086x elapsed); runtime/closure-5k (gc, 1.059x elapsed); runtime/closure-5k
(arena, 1.164x elapsed); runtime/vector-update-2k (gc, 1.085x elapsed);
runtime/vector-update-2k (arena, 1.150x elapsed).

## wm

| Workload | 375 GC ms | 376 GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| wm-callback-chain | 0.455688 | 0.482523 | 0.641250 | 0.944x | 0.939x |
| wm-event-dispatch | 0.831268 | 0.860114 | 0.213500 | 0.966x | 0.973x |
| wm-focus-cycle | 0.456601 | 0.482654 | 0.378250 | 0.946x | 0.939x |
| wm-tiling-layout | 0.247869 | 0.266426 | 0.113500 | 0.930x | 0.921x |
| wm-workspace-move | 0.975406 | 0.989105 | 0.173500 | 0.986x | 0.983x |
| wm-keybindings | 0.977073 | 0.978232 | 0.279750 | 0.999x | 1.010x |
| wm-hooks | 2.185538 | 2.184678 | 0.354500 | 1.000x | 0.971x |
| wm-lifecycle | 0.872907 | 0.876176 | 0.126000 | 0.996x | 0.988x |
| wm-macro-config | 4.409163 | 4.414306 | 5.251500 | 0.999x | 0.999x |
| wm-config-load-tree | 4.650145 | 4.652967 | 8.938250 | 0.999x | 1.008x |
| wm-reload-live | 4.882258 | 4.893859 | 8.089250 | 0.998x | 1.001x |
| wm-session-replay | 4.887831 | 4.928633 | 7.996000 | 0.992x | 0.995x |

## runtime

| Workload | 375 GC ms | 376 GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| tail-sum-10k | 0.005606 | 0.005606 | 0.033670 | 1.000x | 1.000x |
| fib-20 | 0.147120 | 0.147616 | 0.310680 | 0.997x | 1.007x |
| closure-5k | 0.002480 | 0.002626 | 0.015510 | 0.944x | 0.859x |
| list-3k | 0.007217 | 0.007213 | 0.059860 | 1.001x | 0.999x |
| flonum-sum-2k | 0.002378 | 0.002374 | 0.095750 | 1.002x | 1.000x |
| bignum-fib-200 | 0.056851 | 0.056452 | 0.005417 | 1.007x | 0.996x |
| rational-harmonic-80 | 0.103037 | 0.103974 | 0.049125 | 0.991x | 1.000x |
| integer-divmod-5k | 0.007918 | 0.007910 | 0.168333 | 1.001x | 1.000x |
| list-map-1k | 0.134401 | 0.135601 | 0.048500 | 0.991x | 1.015x |
| list-reverse-2k | 0.068019 | 0.066531 | 0.060667 | 1.022x | 1.026x |
| vector-update-2k | 0.056469 | 0.061280 | 0.016167 | 0.921x | 0.869x |
| bytevector-fill-4k | 0.080535 | 0.081814 | 0.086167 | 0.984x | 1.022x |
| hashtable-count-1k | 0.459774 | 0.458597 | 6.016667 | 1.003x | 0.999x |
| string-build-1k | 0.047774 | 0.045505 | 0.042583 | 1.050x | 1.048x |
| string-scan-4k | 0.758616 | 0.098669 | 0.043833 | 7.689x | 7.905x |
| unicode-scan-1k | 0.203195 | 0.035595 | 0.011750 | 5.708x | 5.536x |
| datum-read-write-200 | 1.579560 | 1.551676 | 2.265000 | 1.018x | 0.999x |
| closure-mutate-2k | 0.002901 | 0.002892 | 0.008417 | 1.003x | 1.004x |
| higher-order-2k | 0.004086 | 0.004076 | 0.006417 | 1.002x | 1.000x |
| callcc-escape-1k | 0.092902 | 0.093538 | 0.006667 | 0.993x | 0.997x |
| values-consumer-1k | 0.001547 | 0.001560 | 0.004417 | 0.992x | 1.000x |
| dynamic-wind-200 | 0.150374 | 0.150109 | 0.012750 | 1.002x | 0.982x |
| goops-dispatch-1k | 0.788746 | 0.786212 | 0.110250 | 1.003x | 0.999x |
| goops-allocate-200 | 0.085551 | 0.085922 | 0.054750 | 0.996x | 0.992x |

Build: `vile-resume.9nzfjawv`. Verification: `vile-resume.4chozc_f`. Measurement:
`vile-resume.qjz5py7y`. Recovery: `validation/text376/`.
