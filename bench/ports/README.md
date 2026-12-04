# Port input benchmark

Build on the validation host, then run separately:

```sh
v -cc gcc -prod -o /tmp/vile-ports bench/ports
/tmp/vile-ports --size 1000000 --samples 15
```

Each case warms once and reports an odd-sample median. Timing includes port creation,
buffering, framing, validation, and mutable datum conversion from a prepared in-memory
Reader. Results/counts/sums are checked; a failure exits nonzero. Filesystem I/O,
process startup, and evaluation are excluded.

## Historical comparison

Three alternating rounds, five measured samples per case after warmup. Entries are
medians of the three round medians, with identical lexer/reader and harness:

| Input | Initial port path ms | Optimized path ms |
| --- | ---: | ---: |
| 1 MB string | 8.657 | 2.691 |
| 3 MB escaped string | 33.922 | 24.262 |
| 1 MB identifier | 7.349 | 0.827 |
| 1 million integers in one list | 239.544 | 171.445 |
| 1 million separate integers | 452.371 | 115.323 |

The optimized path uses bounded word scanning, `memchr` for quotes, borrowed numeric
spans, and a scalar shortcut without a reader arena. `-d vile_scalar` selects portable
framing. A separate 15-sample run after file-controller/readiness support measured
2.439/24.437/0.750/167.026/118.984 ms respectively; it is not part of the alternating
comparison.
