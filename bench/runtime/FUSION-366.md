# Ordinary interpreter operand fusion (366)

The ordinary VM can combine a cached global primitive load, two pure operand loads and their binary call. It resolves the live procedure and checks owner, primitive mode and extension state on every use. Local, constant and already-resolved global operands remain live reads. Existing checked small-integer arithmetic, comparisons and division APIs, and valid vector reads, supply the result. Unsupported shapes, types, indexes, uninitialized operands, promoted arithmetic and extended or rebound procedures retain the original instruction path.

Successful fusion preserves the global load plus both operand loads, the call instruction and its application in the virtual step count. With a positive instruction limit, all four remaining charges must fit; otherwise the original sequence preserves exact denial positions and error ordering. Controlled execution, single-instruction execution and hard-bounded VMs retain normal dispatch. Tail results use the existing return path. Original bytecode remains immutable; no new opcode, JIT, procedure cache, per-call allocation or GC dependency is introduced. The one-slot operand-stack integration test verifies that fusion is actually exercised for both unlimited and limited execution.

All 122 relevant ordinary-interpreter cases and 147 native/fallback cases pass under both ASan/UBSan and Boehm, plus CLI and default-build budget checks. Coverage includes comparison with single-instruction results/errors/exact step counts, every limit from 1 through 47 on representative programs, bounded-dispatch budgets, live bindings, primitive extensions, both syntaxes, large indexes, vector identities, continuation reentry, source locations, controls, namespaces, libraries, stack roots, parameters and arena ownership. Tests ran in serial groups under the shared lock.

All 36 unchanged workloads are included: 24 runtime and 12 mock-WM, retained365 interpreter GC/arena and new366 interpreter GC/arena, plus Guile 3.0.10 with frozen guild-O2 wrappers and default JIT. Ten fresh processes per configuration/workload give nine retained process samples. All 1800 checked rows pass; every Vile warmup/measured native entry, compilation and cache counter is zero. Builds and tests were separate from timings on the same idle Intel Mac mini using hash-verified snapshots. Prepared per-call medians exclude parsing, setup and first use; raw first-call and whole-process times remain available.

All eight 4-versus-400-call scaling groups pass with three repeats per count, at least 20x total-time growth, and zero native execution/compilation. Fixtures, four-input oracles, batch sizes and five warmup calls are unchanged. The initial unbounded-only trial is archived separately in validation/interpreter366-initial-trial; this retained version also preserves instruction-limited execution.

| Suite | GC gain vs365 | Arena gain vs365 | Guile advantage over GC | Guile advantage over arena |
|---|---:|---:|---:|---:|
| wm | 1.086x | 1.039x | 5.292x | 5.592x |
| runtime | 1.158x | 1.087x | 8.562x | 8.771x |
| all36 | 1.134x | 1.071x | 7.293x | 7.549x |

Guile advantage is Vile time divided by Guile time: above one means Guile is faster. All 36 gives every workload equal weight. Guile still leads; the full 1.5x-faster goal is unmet and final 31-sample/full-objective verification remains outstanding. This report measures the interpreter; previous native-backend comparisons keep their own source snapshots.

Regressions over 5%: none. All losses remain in the tables and aggregates.

## wm

| Workload | 365 GC ms | 366 GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| wm-callback-chain | 6.719373 | 5.861682 | 0.638000 | 1.146x | 1.068x |
| wm-event-dispatch | 4.965728 | 4.338440 | 0.217000 | 1.145x | 1.078x |
| wm-focus-cycle | 5.767695 | 5.147343 | 0.376750 | 1.121x | 1.061x |
| wm-tiling-layout | 3.383201 | 2.942721 | 0.112000 | 1.150x | 1.079x |
| wm-workspace-move | 1.808150 | 1.577004 | 0.175500 | 1.147x | 1.051x |
| wm-keybindings | 4.608124 | 4.656257 | 0.281000 | 0.990x | 1.004x |
| wm-hooks | 3.772251 | 3.449262 | 0.356250 | 1.094x | 1.018x |
| wm-lifecycle | 1.350151 | 1.197560 | 0.126500 | 1.127x | 1.037x |
| wm-macro-config | 4.633873 | 4.587702 | 5.306000 | 1.010x | 0.988x |
| wm-config-load-tree | 5.221862 | 5.199470 | 9.008000 | 1.004x | 1.001x |
| wm-reload-live | 9.257064 | 8.637413 | 8.151500 | 1.072x | 1.049x |
| wm-session-replay | 8.614970 | 8.191994 | 8.072500 | 1.052x | 1.033x |

## runtime

| Workload | 365 GC ms | 366 GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| tail-sum-10k | 1.275775 | 0.864289 | 0.033700 | 1.476x | 1.269x |
| fib-20 | 7.044478 | 5.554287 | 0.311880 | 1.268x | 1.113x |
| closure-5k | 0.906856 | 0.705025 | 0.015560 | 1.286x | 1.167x |
| list-3k | 1.264716 | 1.140690 | 0.059910 | 1.109x | 1.077x |
| flonum-sum-2k | 0.557068 | 0.499896 | 0.095750 | 1.114x | 1.052x |
| bignum-fib-200 | 0.057781 | 0.051228 | 0.005500 | 1.128x | 1.088x |
| rational-harmonic-80 | 0.096391 | 0.095131 | 0.049250 | 1.013x | 1.014x |
| integer-divmod-5k | 1.141159 | 0.872535 | 0.168417 | 1.308x | 1.155x |
| list-map-1k | 0.144778 | 0.128007 | 0.048833 | 1.131x | 1.100x |
| list-reverse-2k | 0.659397 | 0.667240 | 0.060667 | 0.988x | 1.001x |
| vector-update-2k | 0.521353 | 0.423130 | 0.016167 | 1.232x | 1.117x |
| bytevector-fill-4k | 1.047324 | 0.832700 | 0.086083 | 1.258x | 1.156x |
| hashtable-count-1k | 0.506671 | 0.446189 | 5.978750 | 1.136x | 1.046x |
| string-build-1k | 0.047442 | 0.043217 | 0.042750 | 1.098x | 1.043x |
| string-scan-4k | 1.045305 | 0.963457 | 0.043750 | 1.085x | 1.029x |
| unicode-scan-1k | 0.278245 | 0.255439 | 0.011750 | 1.089x | 1.012x |
| datum-read-write-200 | 1.232596 | 1.226374 | 2.280875 | 1.005x | 1.012x |
| closure-mutate-2k | 0.443669 | 0.357397 | 0.008500 | 1.241x | 1.110x |
| higher-order-2k | 0.617119 | 0.507007 | 0.006333 | 1.217x | 1.143x |
| callcc-escape-1k | 0.130682 | 0.087166 | 0.006750 | 1.499x | 1.302x |
| values-consumer-1k | 0.681191 | 0.627868 | 0.004417 | 1.085x | 1.054x |
| dynamic-wind-200 | 0.158416 | 0.142880 | 0.012750 | 1.109x | 1.067x |
| goops-dispatch-1k | 0.770795 | 0.745191 | 0.110375 | 1.034x | 1.010x |
| goops-allocate-200 | 0.110258 | 0.103893 | 0.054875 | 1.061x | 1.012x |

Build snapshot: vile-resume.a_kbdort. Verification: vile-resume.kkhk91pc. Measurement: vile-resume.exqugc5a. Recovery: validation/interpreter366/.
