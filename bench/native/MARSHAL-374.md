# Direct native value conversions (374)

The native bridge converts supported scalar and sequence handles directly, using a reserved unsupported marker inside each private host helper. Removing optional payload wrappers lets the two-word results use the ordinary return registers. Callers reject unsupported handles before mutation, publication or transaction commit.

The generated-code ABI, accepted value kinds, owner/lifetime policy and native cache protocol are unchanged. The existing callbacks, capture guards and vector/byte journals still own validation, commit and rollback. This changes only conditional native files; the ordinary interpreter keeps retained370.

All 151 native/fallback cases pass under ASan/UBSan and Boehm. The new integration regression verifies false, nil and unspecified as successful results, exact integer limits, signed-zero and NaN bits, readonly vector/bytevector handles and 26 native hits without deoptimization. Existing tests cover opaque values, invalid indexes, private pairs, overflow rollback, capture aliasing, arena ownership and collection of overwritten payloads. A test-only scalar readonly assertion also failed the unchanged baseline; the corrected test checks readonly on vector/bytevector handles while retaining all scalar kind/bit checks. The original failures and baseline probe remain preserved. Passing sanitizer groups were reused only after exact production/test-source hash checks, with provenance saved.

For a retained candidate, CLI checks for both syntaxes and default-build budget verification must also pass. All 1800 comparison results use the same idle Intel Mac mini, all 24 runtime and 12 mock-WM workloads, two unchanged baseline-native373 (retained370 source) collectors, two candidate374 collectors, and Guile 3.0.10 with unchanged guild-O2 wrappers/default JIT. Ten fresh processes per configuration/workload give nine retained samples. The four-input oracles, fixtures, batch sizes and five warmup calls are unchanged. Prepared medians exclude initial setup/first use; repeated loading and macro work inside workloads remain counted. Raw first-call and whole-process observations remain available.

Builds and correctness checks ran separately. A separate cache-population job produced all 144 cold observations; the measurement job reused the same immutable snapshot and cache context. All 1440 native comparison processes compiled zero sources during warmup and measurement. All 32 scaling groups passed 4 versus 400 calls with three repeats per count, total-time ratios at least 20 and no native compilation. All workloads and losses remain included.

| Suite | GC gain vs373 | Arena gain vs373 | Guile/new GC | Guile/new arena |
|---|---:|---:|---:|---:|
| wm | 1.078× | 1.079× | 0.497× | 0.481× |
| numeric | 1.016× | 1.014× | 1.000× | 1.029× |
| all36 | 1.036× | 1.035× | 0.792× | 0.798× |

Guile/Vile ratios above one favor Vile. The all36 row gives every unchanged workload equal weight; both suite aggregates are also reported separately. The requested full 1.5× advantage remains unproven; the final 31-sample and full-objective gates are outstanding.

Regressions over 5% against373: none. All losses remain in the tables and aggregates.

## wm

| Workload | 373 GC ms | 374 GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| wm-callback-chain | 0.567488 | 0.446990 | 0.637500 | 1.270× | 1.249× |
| wm-event-dispatch | 0.904584 | 0.822565 | 0.214750 | 1.100× | 1.099× |
| wm-focus-cycle | 0.600147 | 0.451874 | 0.381250 | 1.328× | 1.311× |
| wm-tiling-layout | 0.309092 | 0.242092 | 0.109500 | 1.277× | 1.283× |
| wm-workspace-move | 0.985497 | 0.984932 | 0.177750 | 1.001× | 1.024× |
| wm-keybindings | 4.267456 | 4.249922 | 0.280000 | 1.004× | 1.012× |
| wm-hooks | 2.167765 | 2.155473 | 0.359750 | 1.006× | 1.015× |
| wm-lifecycle | 0.875527 | 0.873243 | 0.125500 | 1.003× | 1.016× |
| wm-macro-config | 4.405054 | 4.395072 | 5.255000 | 1.002× | 0.994× |
| wm-config-load-tree | 4.984316 | 5.009127 | 8.977750 | 0.995× | 0.993× |
| wm-reload-live | 4.940798 | 4.870306 | 8.117000 | 1.014× | 1.020× |
| wm-session-replay | 5.235804 | 5.152889 | 8.014500 | 1.016× | 0.999× |

## numeric

| Workload | 373 GC ms | 374 GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| tail-sum-10k | 0.005606 | 0.005606 | 0.033720 | 1.000× | 0.999× |
| fib-20 | 0.147758 | 0.147064 | 0.310710 | 1.005× | 0.999× |
| closure-5k | 0.002693 | 0.002698 | 0.015600 | 0.998× | 0.998× |
| list-3k | 0.007219 | 0.007211 | 0.059930 | 1.001× | 0.999× |
| flonum-sum-2k | 0.002387 | 0.002381 | 0.096000 | 1.002× | 1.000× |
| bignum-fib-200 | 0.057185 | 0.057053 | 0.005417 | 1.002× | 1.001× |
| rational-harmonic-80 | 0.103481 | 0.103245 | 0.051250 | 1.002× | 0.999× |
| integer-divmod-5k | 0.007914 | 0.007912 | 0.167917 | 1.000× | 1.000× |
| list-map-1k | 0.134802 | 0.133851 | 0.048417 | 1.007× | 1.001× |
| list-reverse-2k | 0.068406 | 0.067358 | 0.060583 | 1.016× | 0.995× |
| vector-update-2k | 0.072497 | 0.055151 | 0.016167 | 1.315× | 1.314× |
| bytevector-fill-4k | 0.086329 | 0.080372 | 0.086083 | 1.074× | 1.110× |
| hashtable-count-1k | 0.461593 | 0.459268 | 5.933083 | 1.005× | 0.996× |
| string-build-1k | 0.047770 | 0.047764 | 0.042583 | 1.000× | 1.000× |
| string-scan-4k | 0.752590 | 0.753785 | 0.043750 | 0.998× | 0.997× |
| unicode-scan-1k | 0.201637 | 0.201486 | 0.011750 | 1.001× | 0.995× |
| datum-read-write-200 | 1.570969 | 1.562193 | 2.259625 | 1.006× | 1.001× |
| closure-mutate-2k | 0.002885 | 0.002904 | 0.008500 | 0.993× | 1.000× |
| higher-order-2k | 0.004076 | 0.004072 | 0.006333 | 1.001× | 1.000× |
| callcc-escape-1k | 0.092138 | 0.092180 | 0.006583 | 1.000× | 0.998× |
| values-consumer-1k | 0.001561 | 0.001547 | 0.004417 | 1.009× | 0.999× |
| dynamic-wind-200 | 0.149603 | 0.149998 | 0.012667 | 0.997× | 0.998× |
| goops-dispatch-1k | 0.786745 | 0.790537 | 0.110375 | 0.995× | 0.999× |
| goops-allocate-200 | 0.085599 | 0.085335 | 0.054750 | 1.003× | 0.992× |

Build: `vile-resume.vw0ekm2s`. Verification: `vile-resume.vw0ekm2s`. Measurement: `vile-resume.u268ua45`. Recovery: `validation/marshalling374/`.
