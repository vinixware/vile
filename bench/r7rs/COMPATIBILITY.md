# R7RS compatibility check

Pinned upstream revision: `85f6acdc4cc4e2b857f307ba56bd0ba931dcccd1`. All 56 imported workloads were attempted on each of interpreted Vile with GC, native Vile with GC, and Guile 3.0.10. Guile compiled all 56 sources; both Vile drivers built successfully.

This is an execution/oracle check, not a speed comparison. Only the repetition count was changed to one; original problem sizes, fixtures and expected results remain intact. Each process had a 30-second wall limit and a 1024 MiB sampled process-tree RSS limit. A timeout or memory limit is not an incorrect-result finding. Completed observations and failures are preserved.

| Engine | Passed | Time limit | Memory limit | Other failures |
|---|---:|---:|---:|---:|
| interpreter-gc | 41 | 11 | 3 | 1 |
| native-gc | 42 | 11 | 2 | 1 |
| guile-3 | 51 | 3 | 1 | 1 |

| Workload | Interpreted GC | Native GC | Guile 3 |
|---|---|---|---|
| ack | timeout | timeout | passed |
| array1 | passed | passed | passed |
| browse | passed | passed | passed |
| bv2string | passed | passed | passed |
| cat | passed | passed | passed |
| chudnovsky | passed | passed | passed |
| compiler | passed | passed | passed |
| conform | passed | passed | passed |
| cpstak | timeout | timeout | timeout |
| ctak | timeout | timeout | timeout |
| deriv | passed | passed | passed |
| destruc | passed | passed | passed |
| diviter | passed | passed | passed |
| divrec | passed | passed | passed |
| dynamic | passed | passed | passed |
| earley | memory-limit | timeout | memory-limit |
| equal | passed | passed | timeout |
| fft | passed | passed | passed |
| fibc | passed | passed | passed |
| fibfp | passed | passed | passed |
| gcbench | passed | passed | passed |
| graphs | timeout | timeout | passed |
| lattice | timeout | timeout | passed |
| matrix | passed | passed | passed |
| maze | passed | passed | passed |
| mazefun | passed | passed | passed |
| mbrot | passed | passed | passed |
| mbrotZ | passed | passed | passed |
| mperm | memory-limit | memory-limit | passed |
| nboyer | timeout | timeout | passed |
| nqueens | timeout | timeout | passed |
| ntakl | timeout | timeout | passed |
| nucleic | passed | passed | passed |
| paraffins | memory-limit | memory-limit | passed |
| parsing | passed | passed | passed |
| peval | passed | passed | passed |
| pi | passed | passed | passed |
| pnpoly | passed | passed | passed |
| primes | passed | passed | passed |
| puzzle | passed | passed | passed |
| quicksort | passed | passed | passed |
| ray | passed | passed | passed |
| read0 | runtime-error | runtime-error | oracle-error |
| read1 | passed | passed | passed |
| sboyer | timeout | timeout | passed |
| scheme | passed | passed | passed |
| simplex | passed | passed | passed |
| slatex | passed | passed | passed |
| string | passed | passed | passed |
| sum1 | passed | passed | passed |
| sumfp | passed | passed | passed |
| tail | passed | passed | passed |
| tak | timeout | passed | passed |
| takl | timeout | timeout | passed |
| triangl | passed | passed | passed |
| wc | passed | passed | passed |

`read0` is the unfinished reader test that upstream omits from its usual benchmark list. It remains included here.

- interpreter-gc: `with-exception-handler` is unbound; exception recovery required by this test is unavailable.
- native-gc: `with-exception-handler` is unbound; exception recovery required by this test is unavailable.
- guile-3: the upstream result predicate failed; raw logs retain the individual reader discrepancies.

Upstream predicates have varying strength; passing means those checks and the bridge checks passed, not independent formal validation.

Source snapshot: `vile-resume.tgb0ub3m`. Raw logs and records: `vile-resume.tgb0ub3m/r7rs-results-v1`. These observations are separate from the frozen 36-workload prepared comparison.
