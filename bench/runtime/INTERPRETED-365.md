# Interpreted Vile versus Guile 3: one pass (365)

One fresh process per workload/configuration on the idle Intel Mac mini: all 24 runtime and 12 mock-WM workloads, interpreted Vile with Boehm and arena allocation, and Guile 3.0.10. Both Vile drivers were built without vile_native; all measured and warmup native-entry and compilation counters are zero. Frozen four-input workloads, checked oracles, batch counts and five warmup calls are unchanged. Guile uses the existing guild-O2 wrappers and default JIT. Builds and timing ran separately under the shared serial validation lock from hash-verified snapshots.

This is a requested single pass, with no repeated-process uncertainty estimate. Prepared per-call times exclude parsing, setup and first use; first-call and whole-process timings remain in the raw data. All cases are included with equal weights in geometric means. Ratios below one favor Vile; above one mean Guile is faster.

| Suite | Vile GC / Guile | Vile arena / Guile | GC wins | Arena wins |
|---|---:|---:|---:|---:|
| wm | 5.799x | 5.801x | 2/12 | 1/12 |
| runtime | 9.901x | 9.505x | 2/24 | 2/24 |
| all36 | 8.284x | 8.063x | 4/36 | 3/36 |

## wm

| Workload | Vile GC ms | Vile arena ms | Guile ms | GC / Guile |
|---|---:|---:|---:|---:|
| wm-callback-chain | 6.791821 | 6.323051 | 0.643250 | 10.559x |
| wm-event-dispatch | 4.986743 | 4.974410 | 0.215000 | 23.194x |
| wm-focus-cycle | 6.116308 | 5.784451 | 0.381000 | 16.053x |
| wm-tiling-layout | 3.390188 | 3.202830 | 0.109250 | 31.031x |
| wm-workspace-move | 1.806539 | 1.770973 | 0.173750 | 10.397x |
| wm-keybindings | 4.584661 | 5.436539 | 0.278750 | 16.447x |
| wm-hooks | 3.745429 | 3.686877 | 0.354500 | 10.565x |
| wm-lifecycle | 1.359760 | 1.376642 | 0.132500 | 10.262x |
| wm-macro-config | 4.612294 | 5.684014 | 5.365000 | 0.860x |
| wm-config-load-tree | 5.482037 | 5.124184 | 9.157250 | 0.599x |
| wm-reload-live | 9.473641 | 8.949886 | 8.128500 | 1.165x |
| wm-session-replay | 8.584143 | 8.231735 | 8.047750 | 1.067x |

## runtime

| Workload | Vile GC ms | Vile arena ms | Guile ms | GC / Guile |
|---|---:|---:|---:|---:|
| tail-sum-10k | 1.278312 | 1.154594 | 0.033710 | 37.921x |
| fib-20 | 7.403341 | 6.483276 | 0.313890 | 23.586x |
| closure-5k | 0.915443 | 0.838707 | 0.015540 | 58.909x |
| list-3k | 1.263443 | 1.200721 | 0.058330 | 21.660x |
| flonum-sum-2k | 0.558172 | 0.528272 | 0.095750 | 5.829x |
| bignum-fib-200 | 0.057748 | 0.057900 | 0.006083 | 9.493x |
| rational-harmonic-80 | 0.096386 | 0.107242 | 0.051875 | 1.858x |
| integer-divmod-5k | 1.234502 | 1.031698 | 0.167833 | 7.356x |
| list-map-1k | 0.144732 | 0.143522 | 0.048417 | 2.989x |
| list-reverse-2k | 0.638601 | 0.631547 | 0.061333 | 10.412x |
| vector-update-2k | 0.519015 | 0.473279 | 0.016167 | 32.104x |
| bytevector-fill-4k | 1.051203 | 0.962958 | 0.086167 | 12.200x |
| hashtable-count-1k | 0.508822 | 0.491591 | 5.947667 | 0.086x |
| string-build-1k | 0.046657 | 0.055715 | 0.042917 | 1.087x |
| string-scan-4k | 1.042251 | 0.982327 | 0.043750 | 23.823x |
| unicode-scan-1k | 0.277674 | 0.261732 | 0.011750 | 23.632x |
| datum-read-write-200 | 1.237333 | 1.358848 | 2.256000 | 0.548x |
| closure-mutate-2k | 0.442911 | 0.401318 | 0.008417 | 52.623x |
| higher-order-2k | 0.619800 | 0.576316 | 0.006333 | 97.863x |
| callcc-escape-1k | 0.130963 | 0.117458 | 0.006667 | 19.644x |
| values-consumer-1k | 0.671904 | 0.561836 | 0.004417 | 152.129x |
| dynamic-wind-200 | 0.159192 | 0.158430 | 0.013333 | 11.939x |
| goops-dispatch-1k | 0.767745 | 0.769120 | 0.107375 | 7.150x |
| goops-allocate-200 | 0.110254 | 0.117485 | 0.055625 | 1.982x |

Build snapshot: vile-resume.0jrldrc2. Measurement snapshot: vile-resume.9252bjtc.
