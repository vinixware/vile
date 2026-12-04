# Language support

Vile is an R5RS-based dialect with selected R6RS/R7RS extensions. Scheme and
Vile syntax expose the same language. Libraries use R7RS-small declarations;
unversioned `(rnrs ...)` names are aliases for selected binding collections.
There are no standards profiles or separate compatibility runtimes.

## Implemented

| Area | Support |
|---|---|
| Core | Lexical closures, mutation, proper tail calls, internal definitions, `case-lambda`, `letrec*`, `when`, `unless` |
| Control | Multishot continuations, `dynamic-wind`, multiple values and binding forms, parameters, promises, `delay-force` |
| Macros | Hygienic `syntax-rules`, custom ellipses, `syntax-case`, syntax objects, quasisyntax |
| Readers | Unicode identifiers, case directives, escaped names, nested/datum comments, shared and cyclic data, bytevectors |
| Numbers | Arbitrary-size exact integers and rationals, binary64 reals, exact/inexact complex numbers, division families, fixnum/flonum/bitwise libraries |
| Collections | Mutable pairs, strings, vectors, bytevectors, hashtables, enumerations, list utilities, stable sorting |
| Unicode | Unicode 17 character properties, scalar/full casing, folding, comparison, hashing, normalization |
| Records | R7RS records; selected R6RS syntax, inheritance, protocols, inspection, sealed and opaque types |
| Libraries | `define-library`, import transformations, file discovery, private namespaces, `environment`, datum `eval` |
| Source files | `load`, lexical `include` / `include-ci`, declaration inclusion, `cond-expand` |
| I/O | Text/binary memory and file ports, borrowed V streams, custom Scheme ports, duplex streams, seeking, transcoders, buffering, half-close |
| System | Arguments, environment variables, file existence/deletion, time/jiffies, host-controlled exits |
| GOOPS | Classes, generic methods, inheritance, shared/virtual slots, accessors, hooks, reflection, metaclasses, redefinition/migration, cloning, printers, finalizers |
| Vile syntax | Calls, infix operators, blocks, functions, indexing, `for`, `while`, `break`, `continue`, `return`, extended formals |
| Embedding | Native callbacks, reentry, isolated namespaces, GC-free arenas, bounded VMs, cooperative cancellation |
| Limits | Instructions, frames, macro expansion, sampled arena usage, owned files, decoded compiler lists, hard arena chunk budgets |

See the [language reference](docs/language.md), [host API](scheme/README.md),
[port reference](docs/ports.md), and [GOOPS reference](docs/goops.md) for behavior
and limitations.

## Remaining work and exclusions

- [ ] Audit the remaining allocation-failure paths for reusable bounded VMs.
  Some interrupted mutations still disable the handle; see [bounded VMs](docs/resources.md#bounded-vms).
- [ ] Add further hard resource controls where needed. Instruction budgets and
  sampled usage do not bound primitive/native work or total process memory.

Scheme exception handling and the R6RS condition hierarchy are excluded.
Transcript procedures are unsupported. R6RS `library` forms, versioned imports,
and expansion/run phases are outside the chosen library system. Complete R6RS
or R7RS conformance is not claimed.

## Adding features

Choose extensions for their use in Vile. Document one behavior where reports
conflict. Extend the existing compiler and runtime, preserve allocator lifetimes,
and avoid unnecessary copies.

Add independent semantic fixtures and exercise both frontends. Check source
locations, shadowing, tail calls, continuation reentry, mutation/aliasing, and
ownership where affected. Run relevant correctness and sanitizer checks; measure
representative workloads for changes to dispatch, representation, or allocation.
