# Native private named loops (362)

Compiler-generated named-let wrappers can lower to private native locals. The existing nonescaping-helper proof checks every loop-procedure use. Eligible self tail calls move evaluated arguments and jump back to the loop entry, including calls through private binding helpers. Internal definitions reset on every iteration. Non-tail recursion, escaping or rebound loop procedures, unsupported operations and host budgets retain interpreter behavior.

Normalization removes only the exact compiler wrapper and adjusts lexical references in its descendants. The original VM bytecode remains unchanged for replay. No new VM operation, environment allocation or GC dependency is introduced. Native capture staging and vector rollback remain in force.

Unchanged procedure parameters use direct native calls through their guarded providers. Every native function entry rechecks the selected procedure ID, including internal recursive calls and self tail jumps. Assignment keeps dynamic dispatch. Function-argument loops and standalone compiler wrappers retain the smaller existing loop-body entry; named loops inside other eligible callers can still flatten. Disabled plans skip argument validation before returning to the VM.

All 101 native cases passed freshly under ASan/UBSan and Boehm. The CLI checks, default-build budget regression, and both production collector builds passed. New coverage includes initializer order, nested and sequential loops, implicit Vile tail calls, pending non-tail work, per-iteration uninitialized locals, escaped/rebound self bindings, rollback after writes, and full-state interpreter comparisons for the actual WM focus/layout/scoring roots. Additional cases check changing environments of procedure arguments, parameter assignment, and changed-callback recursion with vector rollback.

The same idle Intel i3 Mac mini ran all 24 runtime and 12 mock-WM workloads serially from hash-verified snapshots, separately from builds/tests. Retained361 and candidate362 each use arena/Boehm, alongside Guile 3.0.10 with unchanged guild-O2 wrappers and default JIT. All 1,800 comparison results passed: nine retained fresh processes plus one excluded sample per workload/configuration. All 144 cache-population observations are separate; all 1,440 native comparison processes compiled zero sources. Prepared medians exclude setup and first use; raw first-call and process durations remain available. All original workloads and oracles remain included.

All 26 scaling groups passed 4 versus 400 calls, three repetitions per count, with total-time ratios above 20 and zero native compilations. Completed samples are journaled in the same source/cache context.

| Suite | GC gain vs361 | Arena gain vs361 | Guile/new GC | Guile/new arena |
|---|---:|---:|---:|---:|
| wm | 1.310× | 1.322× | 0.440× | 0.418× |
| numeric | 1.072× | 1.074× | 0.594× | 0.593× |

Earlier [loop-only](LOOPS-362-LOOP-TRIAL.md) and [argument-dispatch](LOOPS-362-DISPATCH-TRIAL.md) trials preserve the counter regressions that led to the final entry policy.

Guile/Vile ratios above one favor Vile. The requested full 1.5× advantage remains unproven; the final 31-sample and full-objective gates are outstanding.

Regressions over 5% against361: numeric/rational-harmonic-80 (gc, 1.071× elapsed); numeric/higher-order-2k (gc, 1.068× elapsed); numeric/higher-order-2k (arena, 1.099× elapsed). All losses remain in the tables and aggregates.

## wm

| Workload | 361 GC ms | 362 GC ms | Guile ms | GC gain vs361 | Arena gain vs361 |
|---|---:|---:|---:|---:|---:|
| wm-callback-chain | 0.603605 | 0.568210 | 0.637500 | 1.062× | 1.094× |
| wm-event-dispatch | 1.403918 | 0.928841 | 0.215250 | 1.511× | 1.475× |
| wm-focus-cycle | 3.453834 | 0.594901 | 0.379250 | 5.806× | 6.185× |
| wm-tiling-layout | 0.563833 | 0.307787 | 0.113250 | 1.832× | 1.951× |
| wm-workspace-move | 1.215846 | 1.137891 | 0.178000 | 1.069× | 1.067× |
| wm-keybindings | 4.396718 | 4.571545 | 0.280000 | 0.962× | 1.017× |
| wm-hooks | 2.383701 | 2.330895 | 0.353750 | 1.023× | 1.005× |
| wm-lifecycle | 1.259047 | 1.069490 | 0.125500 | 1.177× | 1.180× |
| wm-macro-config | 4.527306 | 4.483279 | 5.263000 | 1.010× | 0.992× |
| wm-config-load-tree | 5.088006 | 5.015910 | 8.932750 | 1.014× | 1.004× |
| wm-reload-live | 5.641291 | 5.096507 | 8.112000 | 1.107× | 1.097× |
| wm-session-replay | 5.659461 | 5.299323 | 7.974000 | 1.068× | 1.039× |

## numeric

| Workload | 361 GC ms | 362 GC ms | Guile ms | GC gain vs361 | Arena gain vs361 |
|---|---:|---:|---:|---:|---:|
| tail-sum-10k | 0.005620 | 0.005607 | 0.033710 | 1.002× | 1.001× |
| fib-20 | 0.170315 | 0.146821 | 0.310710 | 1.160× | 1.160× |
| closure-5k | 0.002826 | 0.002131 | 0.015550 | 1.326× | 1.301× |
| list-3k | 0.007324 | 0.007291 | 0.060110 | 1.005× | 1.008× |
| flonum-sum-2k | 0.005710 | 0.002373 | 0.095583 | 2.406× | 2.399× |
| bignum-fib-200 | 0.061833 | 0.061778 | 0.005417 | 1.001× | 1.061× |
| rational-harmonic-80 | 0.097277 | 0.104207 | 0.051250 | 0.933× | 0.999× |
| integer-divmod-5k | 0.012360 | 0.007930 | 0.167833 | 1.559× | 1.551× |
| list-map-1k | 0.134002 | 0.130298 | 0.048250 | 1.028× | 1.005× |
| list-reverse-2k | 0.671946 | 0.675109 | 0.060333 | 0.995× | 1.010× |
| vector-update-2k | 0.070827 | 0.073175 | 0.016167 | 0.968× | 0.984× |
| bytevector-fill-4k | 1.022510 | 1.030799 | 0.086083 | 0.992× | 1.001× |
| hashtable-count-1k | 0.489915 | 0.483814 | 5.960333 | 1.013× | 1.000× |
| string-build-1k | 0.048806 | 0.048853 | 0.043000 | 0.999× | 1.006× |
| string-scan-4k | 1.037237 | 1.040166 | 0.043750 | 0.997× | 0.996× |
| unicode-scan-1k | 0.274905 | 0.275788 | 0.011750 | 0.997× | 1.011× |
| datum-read-write-200 | 1.560236 | 1.543387 | 2.249250 | 1.011× | 1.001× |
| closure-mutate-2k | 0.003015 | 0.002976 | 0.008417 | 1.013× | 1.001× |
| higher-order-2k | 0.003822 | 0.004081 | 0.006333 | 0.937× | 0.910× |
| callcc-escape-1k | 0.125564 | 0.126800 | 0.006667 | 0.990× | 1.001× |
| values-consumer-1k | 0.723222 | 0.684656 | 0.004333 | 1.056× | 1.002× |
| dynamic-wind-200 | 0.158583 | 0.160124 | 0.012500 | 0.990× | 0.995× |
| goops-dispatch-1k | 0.785279 | 0.779652 | 0.109000 | 1.007× | 1.001× |
| goops-allocate-200 | 0.112977 | 0.115134 | 0.054375 | 0.981× | 0.999× |

Candidate binaries: `vile-resume.bbpwhsd6/loops362`. Measurement snapshot: `vile-resume.g_g3cvh7`. Recovery archive: `validation/loops362/`.
