# Shared frontend fixtures

Each `.scm` / `.vile` pair is independently written and has one explicit `.out`
oracle. `scheme/alt_extensions_conformance_test.v` runs both files through the
public file API, including extension-based frontend selection. These fixtures
exercise the single shared dialect; they are not standards profiles.

* `values`: R7RS multiple-value bindings, zero/rest formals, simultaneous versus
  sequential scope, internal definition collection, and bounded tail calls.
* `records`: R7RS records plus selected R6RS inheritance/protocol syntax,
  prefixed auxiliary keywords, and hygienic private shorthand helpers.
* `libraries`: R7RS-small declarations and import transformations, reexported
  locations, imported macro literal identity, feature queries, and environments.
* `macros`: R7RS `syntax-rules` custom ellipses, fixed suffixes, vector/improper
  patterns, lexical hygiene, and discarded executable operands.
* `control`: R7RS parameters, multiple values, lazy forcing, `case-lambda`,
  `case` receivers, `letrec*`, `when`, and `unless`.
* `selected`: selected bytevector and pure transcoder libraries, enumeration
  syntax, Unicode hashtable callbacks, sorting, normalization, and large exact
  integers. Every collection uses unversioned R7RS-small imports.
* `loops`: optional `break`, `continue`, and `return`, hygienic discarded macro
  operands, evaluated vector literals, captured per-iteration body locals, and
  lexical shadowing of imported control keywords.

The V tests additionally cover cross-frontend mutation and calls, multishot
continuations, captured binding freshness, native reentry under a parameter
extent, GC retention, malformed/incomplete input, and located semantic errors.
No runtime representation or dispatch changes are needed for this coverage.

The dispatch pair exercises GOOPS primitive aliases, native numeric domains, and
explicit effective-method construction through the same library exports.
The inherited-print pair writes a shared slot through the parent and child,
then checks the text emitted by the child's class printer.
