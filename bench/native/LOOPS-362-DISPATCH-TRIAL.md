# Native loops and argument dispatch: trial (362)

Not retained: the counter regression remains. Both production builds and all 1,800 full-suite comparison results passed, as did all 26 scaling groups. All 144 cold observations are separate, and all 1,440 measured native processes compiled zero sources. Same idle Mac and unchanged 36 cases/Guile wrappers.

The three new argument-dispatch tests, 11 loop tests and seven provider tests passed together without GC (21 cases). That smoke snapshot precedes the additional early return for disabled plans. This trial has not passed a full 101-case sanitizer/Boehm gate or renewed CLI/default checks. The initial loop-only version has separate 98-case qualification.

| Suite | GC gain vs361 | Arena gain vs361 | Guile/new GC | Guile/new arena |
|---|---:|---:|---:|---:|
| wm | 1.310× | 1.329× | 0.440× | 0.419× |
| numeric | 1.050× | 1.049× | 0.582× | 0.579× |

## wm

| Case | Before GC ms | After GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| wm-callback-chain | 0.604011 | 0.559188 | 0.638000 | 1.080× | 1.090× |
| wm-event-dispatch | 1.402136 | 0.933751 | 0.219500 | 1.502× | 1.477× |
| wm-focus-cycle | 3.453301 | 0.592264 | 0.378750 | 5.831× | 6.145× |
| wm-tiling-layout | 0.563446 | 0.310731 | 0.113250 | 1.813× | 1.942× |
| wm-workspace-move | 1.217307 | 1.142436 | 0.173750 | 1.066× | 1.069× |
| wm-keybindings | 4.362599 | 4.526623 | 0.279750 | 0.964× | 1.015× |
| wm-hooks | 2.388235 | 2.319656 | 0.359500 | 1.030× | 1.017× |
| wm-lifecycle | 1.262563 | 1.069858 | 0.125250 | 1.180× | 1.195× |
| wm-macro-config | 4.526868 | 4.497851 | 5.235500 | 1.006× | 1.007× |
| wm-config-load-tree | 5.068423 | 5.017019 | 8.979500 | 1.010× | 1.021× |
| wm-reload-live | 5.631835 | 5.105983 | 8.098500 | 1.103× | 1.096× |
| wm-session-replay | 5.696472 | 5.327957 | 8.002500 | 1.069× | 1.060× |

## numeric

| Case | Before GC ms | After GC ms | Guile ms | GC gain | Arena gain |
|---|---:|---:|---:|---:|---:|
| tail-sum-10k | 0.005619 | 0.005606 | 0.033680 | 1.002× | 1.001× |
| fib-20 | 0.170336 | 0.146801 | 0.311220 | 1.160× | 1.159× |
| closure-5k | 0.002827 | 0.002504 | 0.015590 | 1.129× | 1.031× |
| list-3k | 0.007322 | 0.007292 | 0.059750 | 1.004× | 1.006× |
| flonum-sum-2k | 0.005705 | 0.002373 | 0.095917 | 2.404× | 2.397× |
| bignum-fib-200 | 0.061926 | 0.061902 | 0.005417 | 1.000× | 1.065× |
| rational-harmonic-80 | 0.097265 | 0.104644 | 0.049125 | 0.929× | 1.007× |
| integer-divmod-5k | 0.012349 | 0.007923 | 0.168000 | 1.559× | 1.552× |
| list-map-1k | 0.133959 | 0.130137 | 0.048417 | 1.029× | 1.007× |
| list-reverse-2k | 0.673960 | 0.674039 | 0.060667 | 1.000× | 0.995× |
| vector-update-2k | 0.070903 | 0.073275 | 0.016167 | 0.968× | 0.984× |
| bytevector-fill-4k | 1.021849 | 1.032305 | 0.086083 | 0.990× | 1.003× |
| hashtable-count-1k | 0.483893 | 0.484708 | 5.931667 | 0.998× | 0.999× |
| string-build-1k | 0.048843 | 0.048779 | 0.043000 | 1.001× | 1.009× |
| string-scan-4k | 1.038930 | 1.038533 | 0.043833 | 1.000× | 0.996× |
| unicode-scan-1k | 0.275140 | 0.275592 | 0.011750 | 0.998× | 1.011× |
| datum-read-write-200 | 1.545562 | 1.559607 | 2.255750 | 0.991× | 1.015× |
| closure-mutate-2k | 0.003009 | 0.004047 | 0.008500 | 0.744× | 0.703× |
| higher-order-2k | 0.003838 | 0.004093 | 0.006333 | 0.938× | 0.912× |
| callcc-escape-1k | 0.125532 | 0.126730 | 0.006583 | 0.991× | 0.992× |
| values-consumer-1k | 0.725106 | 0.688368 | 0.004417 | 1.053× | 1.008× |
| dynamic-wind-200 | 0.159456 | 0.159845 | 0.012583 | 0.998× | 0.997× |
| goops-dispatch-1k | 0.784455 | 0.780116 | 0.110375 | 1.006× | 1.002× |
| goops-allocate-200 | 0.112990 | 0.115508 | 0.054625 | 0.978× | 0.998× |

Build: `vile-resume.sdymrrkq`. Measurement: `vile-resume.0uijvrdg`. Recovery archive: `validation/loops362-dispatch-trial/`.

The requested 1.5× overall advantage remains unmet. All losses remain included.
