# Frontend fixtures

Each independently written `.scm` / `.vile` pair has one `.out` oracle.
`scheme/alt_extensions_conformance_test.v` runs both through the public file API,
including extension detection.

| Pair | Coverage |
|---|---|
| `values` | Multiple-value forms, rest/zero formals, scope, tail calls |
| `records` | R7RS records, R6RS inheritance/protocols, hygiene |
| `libraries` | Imports, reexports, macro identity, features, environments |
| `macros` | Custom ellipses, fixed suffixes, vectors/improper patterns, hygiene |
| `control` | Parameters, lazy forcing, `case-lambda`, receivers, `letrec*` |
| `selected` | Bytevectors/transcoders, enums, hashtables, sorting, Unicode, bignums |
| `loops` | Break/continue/return, vector literals, per-iteration locals, shadowing |
| `dispatch` | GOOPS primitive aliases, numeric domains, effective methods |
| `inherited-print` | Inherited shared slots and class printers |

V tests also cover cross-frontend calls/mutation, multishot continuations,
reentrant hosts, GC retention, malformed/incomplete input, and error locations.
