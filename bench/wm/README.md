# Window-manager model benchmarks

Twelve headless workloads run the same Scheme model in Vile and Guile 3. No display
server is needed. The model has 64 client slots, four workspaces, focus/layout policies,
keymaps, hooks, lifecycle transitions, and configuration reloads. Reloads also invoke
retained old callbacks.

| Workload | Work before seed variation |
|---|---|
| `wm-callback-chain` | 4,096 events through a captured callback and four call layers |
| `wm-event-dispatch` | 512 events through eight handlers |
| `wm-focus-cycle` | 2,048 focus changes, switches, and commands |
| `wm-tiling-layout` | 48 layout passes |
| `wm-workspace-move` | 1,024 client moves and repairs |
| `wm-keybindings` | 512 lookups in a macro-defined 32-binding map |
| `wm-hooks` | 1,024 deliveries with captured counters and event consumption |
| `wm-lifecycle` | 1,024 map/unmap operations and client creation |
| `wm-macro-config` | Eight forms expanding/compiling/installing 32 bindings each |
| `wm-config-load-tree` | Four reloads of a four-file source tree |
| `wm-reload-live` | 512 events with reloads and old/new policy calls |
| `wm-session-replay` | 256 mixed events, layouts, reloads, and hooks |

Four seeds vary counts, targets, policy values, and geometry. [model.py](model.py)
derives checksums independently over every state/client field, including dead slots.
`catalog.py` regenerates cases and checks the 48 seed oracles.

State creation is timed. Shared helper/macro definitions and engine setup are outside
timing. Macro/load cases include expansion/compilation; load cases also include source
reads. Filesystem caches are not flushed. Guile uses `guild -O2` and default JIT;
fixture auto-compilation is disabled. Named Guile modules and Vile's interaction
environment are prepared outside timing.

## Run

Use the [shared harness](../native/README.md) and [Mac validation
rules](../../docs/development.md#validation-host):

```sh
python3 bench/native/compare.py build --suite wm --samples 9
python3 bench/native/compare.py verify --suite wm --samples 9
python3 bench/native/compare.py scaling --suite wm --samples 9
python3 bench/native/compare.py measure --suite wm --samples 9
```

Each phase is a separate serial job. Scaling/measurement need an idle Mac. Output
defaults to `wm-results-v1/`; all phases need matching flags/sample counts. Nine samples
suit exploratory runs; the default is 31. Five configurations cover interpreter/native
with arena/GC and Guile. Native caching is off unless selected explicitly. Prepared,
first-call, and process times are reported separately.

The [pilot results](RESULTS.md) and numbered notes under `bench/native` and
`bench/runtime` are historical. The later combined comparison is
[BUDGET-401.md](../runtime/BUDGET-401.md). WM results describe this model and remain
separate from the 24-case runtime suite.
