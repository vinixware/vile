# Borrowed integer-list inputs: initial trial (363)

Not retained. The implementation is being refined to share the private C pair declaration between the importer and generated code, rather than maintaining a separate V layout. The original generated-code pair representation remains 16 bytes.

All 13 focused cases passed under ASan/UBSan; both production builds and the original baseline failure are verified. This trial has not passed the full 114-case sanitizer/Boehm gate or renewed CLI/default checks.

All 1,800 comparison results, 144 separate cold observations and 28 scaling groups passed on the same idle Mac. Nine retained fresh process samples plus one excluded observation cover all 24 runtime and 12 WM workloads, both collectors, retained362 and this candidate, and Guile 3.0.10. All native comparison and scaling processes compiled zero sources. First-call and whole-process observations remain in the raw data.

| Suite | GC gain vs362 | Arena gain vs362 | Guile/new GC | Guile/new arena |
|---|---:|---:|---:|---:|
| wm | 0.995× | 0.994× | 0.439× | 0.418× |
| numeric | 1.098× | 1.107× | 0.652× | 0.656× |

Regressions over 5%: values-consumer-1k (gc, 1.055× elapsed). All losses remain included.

## wm

| Workload | 362 GC ms | Trial GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| wm-callback-chain | 0.559639 | 0.567542 | 0.642000 | 0.986× | 0.988× |
| wm-event-dispatch | 0.930121 | 0.944198 | 0.219000 | 0.985× | 0.999× |
| wm-focus-cycle | 0.594216 | 0.594370 | 0.379500 | 1.000× | 0.982× |
| wm-tiling-layout | 0.310077 | 0.312759 | 0.109500 | 0.991× | 0.984× |
| wm-workspace-move | 1.144995 | 1.147305 | 0.174500 | 0.998× | 0.996× |
| wm-keybindings | 4.532092 | 4.522752 | 0.281500 | 1.002× | 1.002× |
| wm-hooks | 2.333397 | 2.369333 | 0.359000 | 0.985× | 0.995× |
| wm-lifecycle | 1.080393 | 1.082442 | 0.130500 | 0.998× | 0.994× |
| wm-macro-config | 4.486397 | 4.493804 | 5.237500 | 0.998× | 1.018× |
| wm-config-load-tree | 5.026312 | 5.015642 | 8.975750 | 1.002× | 0.985× |
| wm-reload-live | 5.124727 | 5.114073 | 8.115750 | 1.002× | 0.988× |
| wm-session-replay | 5.295388 | 5.331535 | 8.055500 | 0.993× | 0.994× |

## numeric

| Workload | 362 GC ms | Trial GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| tail-sum-10k | 0.005607 | 0.005606 | 0.033670 | 1.000× | 1.000× |
| fib-20 | 0.146834 | 0.146794 | 0.310990 | 1.000× | 1.002× |
| closure-5k | 0.002129 | 0.002131 | 0.015550 | 0.999× | 0.989× |
| list-3k | 0.007293 | 0.007298 | 0.059660 | 0.999× | 1.000× |
| flonum-sum-2k | 0.002386 | 0.002377 | 0.095750 | 1.004× | 1.000× |
| bignum-fib-200 | 0.061818 | 0.061706 | 0.005500 | 1.002× | 1.002× |
| rational-harmonic-80 | 0.103960 | 0.105163 | 0.049125 | 0.989× | 0.997× |
| integer-divmod-5k | 0.007925 | 0.007925 | 0.168500 | 1.000× | 1.000× |
| list-map-1k | 0.130510 | 0.133494 | 0.048667 | 0.978× | 0.967× |
| list-reverse-2k | 0.676404 | 0.068402 | 0.060667 | 9.889× | 12.226× |
| vector-update-2k | 0.071990 | 0.071934 | 0.016167 | 1.001× | 1.000× |
| bytevector-fill-4k | 1.031497 | 1.025969 | 0.086167 | 1.005× | 0.995× |
| hashtable-count-1k | 0.483867 | 0.484419 | 5.984000 | 0.999× | 1.002× |
| string-build-1k | 0.048740 | 0.049218 | 0.043250 | 0.990× | 1.003× |
| string-scan-4k | 1.038155 | 1.033023 | 0.043750 | 1.005× | 0.996× |
| unicode-scan-1k | 0.275627 | 0.272857 | 0.011750 | 1.010× | 0.990× |
| datum-read-write-200 | 1.554899 | 1.555450 | 2.228875 | 1.000× | 1.002× |
| closure-mutate-2k | 0.002995 | 0.003000 | 0.008417 | 0.999× | 1.001× |
| higher-order-2k | 0.004091 | 0.004077 | 0.006417 | 1.003× | 0.999× |
| callcc-escape-1k | 0.126995 | 0.126854 | 0.006583 | 1.001× | 1.005× |
| values-consumer-1k | 0.686289 | 0.723962 | 0.004417 | 0.948× | 0.995× |
| dynamic-wind-200 | 0.160078 | 0.159430 | 0.012500 | 1.004× | 0.996× |
| goops-dispatch-1k | 0.782957 | 0.785133 | 0.109125 | 0.997× | 0.995× |
| goops-allocate-200 | 0.115546 | 0.113772 | 0.054875 | 1.016× | 0.995× |

Build: `vile-resume.h6mckxhc`. Measurement: `vile-resume.r5xvc7pj`. Recovery: `validation/pairs363-initial-trial/`.

The requested full 1.5× advantage remains unmet.
