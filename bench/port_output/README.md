# Port output benchmark

```sh
v -cc gcc -prod -o /tmp/vile-port-output bench/port_output
/tmp/vile-port-output --count 100000 --size 64 --samples 15
```

Build and measure separately on the validation host. A compiled Scheme loop calls
`display` or `write-char` through an in-memory Writer counting bytes/calls. One warmup
precedes median samples; answers and byte/call counts are checked. Timing includes
dispatch/application/GC and excludes compilation and terminal/ filesystem I/O.

## Historical comparison

Three alternating rounds with nine measured samples each; medians of round medians:

| 100k operations | Initial port path ms | Current path ms |
| --- | ---: | ---: |
| Display 64-byte string | 34.714 | 16.360 |
| Display Unicode character | 36.000 | 16.158 |
| Write Unicode character | 25.817 | 16.342 |

The optimized path borrows string bytes and encodes characters on the stack. Dispatch
improvements are also included, so these results do not isolate formatting/allocation
cost.
