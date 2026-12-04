# Language reference

Vile combines an R5RS foundation with selected R6RS/R7RS extensions.
[Language support](../CHECKLIST.md) lists the implemented areas and exclusions.
Both source syntaxes share the behavior below; see [Vile syntax](syntax.md) for
its call and infix notation.

## Reader syntax

Sources start with case folding. `#!fold-case` and `#!no-fold-case` change
subsequent identifiers and character names. Folding uses Unicode 17 without
normalization. Files start independently; the REPL, repeated `-e`, and port reads
retain their reader state. `#!r6rs` is accepted as a comment directive.

Readers accept `#true` / `#false`, nested `#| ... |#` comments, `#;` datum comments,
barred/hex-escaped identifiers, named/hex characters, hexadecimal string escapes,
and string line continuations. Bytevector literals `#u8(...)` and `#vu8(...)`
contain exact bytes in `0..255`.

```scheme
#!no-fold-case
(define Straße 42)
(list Straße #true #:name #u8(0 255))
(define ring '#1=(leaf . #1#))
(eq? ring (cdr ring)) ; #t
```

Datum labels preserve sharing and cycles within one outer datum. Forward
references are supported. Duplicate/unresolved labels and alias-only cycles
are errors. Executable syntax, quasiquote templates, and macro pattern/template
grammars must be finite; macros may capture cyclic data and quote it.

Source literals are immutable. Datum `read` creates mutable containers.
`write` and `display` terminate on cyclic pairs/vectors using labels.
`write-shared` also preserves acyclic sharing, including strings/bytevectors;
`write-simple` emits no labels and rejects cycles. Labels restart per call.

```scheme
(define tail (list 2 3))
(write-shared (list (cons 1 tail) tail)) ; ((1 . #0=(2 3)) #0#)
```

`write` uses readable symbol/string escapes and emits a case directive when
needed for exact symbol spelling. `display` emits raw string/symbol content.
Canonical output uses Scheme datum notation in both syntaxes.

## Bindings and control

Only `#f` is false. Operands evaluate left to right. Procedures support fixed,
dotted, and rest-only formals. Proper tail calls reuse control space.
Definitions may occur throughout procedure/binding bodies, including `begin`
groups. Local names have body-wide scope, initializers run in source order,
and an early read is an error. Empty or declaration-ending bodies return
unspecified. Definitions are invalid in expression operands and `do` commands.

In addition to the core forms, Vile supports `when`, `unless`, `letrec*`,
`case-lambda`, and `case` receiver clauses. Syntax names are shadowable.
`let-values` binds initializer groups simultaneously; `let*-values` makes each
group visible to the next. `define-values` works at top level and internally.
Fixed/dotted/rest formals follow `lambda` rules; result-count mismatches fail.

```scheme
(let-values (((x y) (values 20 22))) (+ x y)) ; 42
(define add (case-lambda ((x) (+ x 1)) ((x y) (+ x y))))
(case 41 ((41) => add)) ; 42
```

`call/cc` captures multishot Scheme continuations. `dynamic-wind` runs after
procedures inside out on continuation exit and before procedures outside in on
entry. Ordinary runtime errors abort the host entry without running user winders.
Host callbacks must propagate control transfers; see [embedding](../scheme/README.md#native-functions).

`make-parameter` creates a procedure: zero arguments read it, one converts and
updates it. `parameterize` evaluates bindings in the outer context and completes
all conversions before installing them. Duplicate parameters use the last
binding. Restoration and continuation reentry do not rerun converters.

```scheme
(define radix (make-parameter 10))
(parameterize ((radix 2)) (number->string 12 (radix))) ; "1100"
(radix) ; 10
```

Promises memoize the first completed result, including under recursive forcing
and continuation reentry. `delay-force` expects another promise and flattens
long forcing chains with bounded forcing stack space. `make-promise` wraps an
eager value or returns an existing promise unchanged. `force` requires a promise;
zero/multiple memoized results are supported. Promises belong to their VM and
use the dynamic context of first force.

`break`, `continue`, and `return` are Vile extensions available in either syntax;
see [control flow](syntax.md#blocks-and-control-flow).

## Macros

`define-syntax`, `let-syntax`, and `letrec-syntax` accept hygienic `syntax-rules`
or transformer procedures. A procedural transformer takes one syntax object
and returns replacement syntax; its initializer cannot capture runtime lexical
variables.

```scheme
(define-syntax twice
  (lambda (form)
    (syntax-case form ()
      ((_ expression)
       #'(let ((value expression)) (+ value value))))))
(twice 21) ; 42
```

`syntax-case` supports optional fenders. `syntax` / `#'`, `with-syntax`, and
`quasisyntax` with unsyntax/splicing construct hygienic templates.
The selected `(vile syntax-case)` / `(rnrs syntax-case)` libraries also export
identifier comparisons, datum/syntax conversion, and temporary generation.

`syntax-rules` supports literal binding identity, dotted/vector patterns, nested
repetition, and a fixed suffix after a repetition. One repetition is allowed per
pattern sequence; template groups must have matching lengths. `_` is a wildcard
unless listed as a literal. `(syntax-rules marker (...) ...)` chooses a custom
ellipsis identifier. Listing that marker as a literal disables repetition;
`(marker template)` escapes ellipsis interpretation in a template.

Introduced names retain definition-site bindings; captured names retain use-site
context. Top-level macro installation happens when execution reaches its
definition. Generated definitions join the surrounding definition group.

## Numbers

Exact integers and rationals promote to arbitrary size and normalize back when
possible. Denominators are positive and reduced. Inexact reals use binary64.
Mixed comparisons use the actual float value without first rounding the exact
operand. Conversion to inexact can report a range error; conversion of finite
floats to exact retains their binary value.

Literal syntax includes radix/exactness prefixes, fractions, decimals, exponent
markers, rectangular/polar complex forms, and unspecified digits. Unspecified
digits select zero and imply inexactness unless explicitly overridden.
Signed decimal infinity/NaN spellings work in source, ports, and conversions;
nondecimal or exact nonfinite notation is rejected.

`number->string` / `string->number` support radices 2, 8, 10, and 16. Explicit
input prefixes override the supplied radix; invalid input returns `#f`.
Decimal float output roundtrips with the minimum significant digits. Other
radices preserve finite values through inexact integer/fraction notation.

The numeric library includes exactness conversions, signs/parity, min/max,
GCD/LCM, rounding, rationalization, powers, roots, and transcendental functions.
`round` uses ties to even. `log` takes an optional base.

```scheme
(call-with-values (lambda () (floor/ -5 2)) list) ; (-3 1)
(call-with-values (lambda () (exact-integer-sqrt 12345)) list) ; (111 24)
```

Division families require integer-valued operands, including inexact integral
floats. `floor/` and `truncate/` return quotient/remainder; scalar variants and
`quotient`, `remainder`, `modulo` are also available. Nonintegral rationals are
outside these procedures' domain. Large exact operands are divided before any
inexact result conversion. `finite?`, `infinite?`, and `nan?` inspect both
components of complex values. Numeric comparisons return false for NaNs.

### Complex numbers

`make-rectangular`, `make-polar`, `real-part`, `imag-part`, `magnitude`, and
`angle` use exact or inexact components. Exact integer powers and perfect roots
remain exact, including `(sqrt -4)` → `0+2i` and `(sqrt 3+4i)` → `2+1i`.
Real-only ordering, rounding, `abs`, and min/max reject non-real values.

After inexact contagion, every zero imaginary component collapses to a real:
`1+0i` becomes `1`, and `1+0.0i` becomes `1.0`. Imaginary signed-zero information
is lost. Branch choices follow R5RS: principal log angle in `(-pi, pi]`, negative
imaginary part for `(asin 2)`, positive for `(acos 2)`, and real part `-pi/2` for
`(atan -2i)`. `angle` at zero, `atan` at ±i, division by zero, exact `log(0)`,
and `log(-0.0)` are errors; `log(+0.0)` is `-inf.0`.

Bare `i` is an identifier; `+i` and `-i` are numbers, while `2i` is invalid.
Exact polar literals are supported only when exactness is provable, such as a
zero radius/angle. Transcendentals use platform math and do not promise correct
rounding or full IEEE Annex-G behavior. Unsupported NaN results from finite
transcendental inputs raise `EvalError`.

### Specialized arithmetic

`(rnrs arithmetic fixnums)`, `(rnrs arithmetic flonums)`, and
`(rnrs arithmetic bitwise)` have `(vile arithmetic ...)` aliases, plus
`(vile fixnums)`, `(vile flonums)`, and `(vile bitwise)`.

Fixnums are signed 64-bit exact integers. Fixnum arithmetic and left shifts
check overflow. Euclidean division has a nonnegative remainder; centered division
uses `[-|divisor|/2, |divisor|/2)`. Carry operations satisfy
`total = low + 2^64 * carry` with a centered signed low word.
`fxbit-set?` sign-extends at indices ≥63; `fxcopy-bit` requires indices <63.
Fields satisfy `0 <= start <= end < 64`.

Exact bitwise operations use infinite two's-complement semantics. Right shifts
of negative integers round down. Storage-producing results are limited to
`2^31 - 2` bits; huge queries/shifts that have small mathematical results need
no huge allocation.

Flonum procedures require inexact real values except for explicit conversions.
They preserve signed zero and IEEE infinity/NaN division; min/max propagate NaNs
and choose −0/+0 on zero ties. Corrected division families return NaNs if no
representable pair meets their equations. Exact-to-flonum overflow is a range
error. R6RS infinity/NaN condition objects are not implemented.

## Collections and Unicode

List searches inspect only the consumed prefix. `find` returns an element,
`memp` a tail, and `assp` an association pair. `for-all` / `exists` short-circuit
with the predicate's actual value. Full multi-list traversals require equal
proper lengths; ordinary `map` / `for-each` stop at the shortest input.

`filter`, `partition`, removal procedures, `fold-left`, `fold-right`, and `cons*`
are exported by `(vile lists)` / `(rnrs lists)`. Predicates/combiners must not
mutate input spines. `partition` returns two lists. Left folds pass the
accumulator first; right folds pass it last.

`list-sort`, `vector-sort`, and `vector-sort!` are stable, with strict-order
comparators and O(n log n) comparisons. Non-destructive sorts share payloads;
`vector-sort!` requires mutable input and commits after comparisons complete.
Use `(vile sorting)` / `(rnrs sorting)`.

Strings use Unicode character indexes; vectors/bytevectors use element indexes.
Copies are shallow and in-place copies support overlap. Unicode 17 provides
character properties, scalar case maps, full string case/folding, word-based
titlecase, and NFD/NFC/NFKD/NFKC normalization. Case-insensitive string comparison
and hashing use full folding without normalization. Changed transformations
return mutable strings; an unchanged result may retain its input's readonly
status. See [Unicode sources](../tools/unicode/README.md).

### Keywords, enumerations, and hashtables

`#:name` is a self-evaluating keyword. Names follow identifier escaping and case
rules; `#:||`, `#:|123|`, and `#:|space name|` are valid. `(vile keywords)` exports
`keyword?`, `symbol->keyword`, and `keyword->symbol`. Equal keyword names compare
equal across VMs; symbols remain a separate type.

`(vile enums)` / `(rnrs enums)` provide `make-enumeration`, `define-enumeration`,
indexers, constructors, membership, set comparisons/operations, and projection.
Sets are immutable and listed in universe order; duplicate symbols collapse.
Each declaration/execution creates a distinct type. Union/intersection/difference
require that type. Cross-type subset/equality also compare universes. Projection
uses the second argument's universe regardless of its selected members.

```scheme
(define-enumeration color (red green blue) colors)
(enum-set->list (colors blue red)) ; (red blue)
```

`(vile hashtables)` / `(rnrs hashtables)` provide eq/eqv/custom tables, lookup,
updates/deletion, copies, snapshots, and hash functions. Tables belong to their
creating VM; key/value payloads are shared. Copies are immutable unless requested
mutable. `hashtable-entries` returns matching key/value vectors in unspecified
order.

Custom hashes return nonnegative exact integers. Hash/equivalence/updater
callbacks must not mutate their target table; structural/string keys must remain
unchanged while stored. Structural hashes handle equal cyclic graphs consistently
with bounded traversal; collisions are resolved by equivalence checks.

### Records and extended procedures

`define-record-type` supports R7RS constructors/predicates/fields and selected
R6RS inheritance, protocols, sealed/opaque behavior, and nongenerative UIDs.
Generative declarations create new descriptors on execution; compatible UIDs
reuse an RTD within a VM. Constructor protocols run on the Scheme machine and
support continuation reentry. Opaque records reject `record-rtd` and return false
from `record?`, while their explicit operations still work. Record/procedural/
inspection collections have `(rnrs records ...)` and `(vile records ...)` aliases.

`(vile optargs)` exports `lambda*` / `define*` with `#:optional`, `#:key`,
`#:rest` (or dotted rest), and `#:allow-other-keys`. Absent defaults are `#f`;
explicit defaults run in declaration order only when absent. Last repeated
keywords win. Rest lists retain original keyword pairs.

`(vile setters)` exports `make-procedure-with-setter` and `setter`.
`(set! (accessor arg) value)` passes accessor arguments followed by the value to
its setter and returns unspecified. Vile spelling is `accessor(arg) = value`.
See [GOOPS](goops.md) for classes and generic methods.

## Files and libraries

`load` evaluates a file in the interaction environment, optionally a supplied
environment, and returns unspecified. Relative paths use the calling source
file's directory, including in saved closures and datum `eval`. With no source
filename, they use the process directory. Loading changes neither process
working directory nor current ports. `.vile` selects Vile syntax.

`include` / `include-ci` splice literal-named files into the surrounding scope.
Lookup uses the containing directory, host include paths, then the process
directory. Includes keep their source paths; ancestry cycles are rejected.
`include-ci` starts folded, and local directives may change the state.

```scheme
(define-library (example counter)
  (export next!)
  (import (scheme base))
  (begin
    (define value 40)
    (define (next!) (set! value (+ value 1)) value)))
(import (example counter))
(next!) ; 41
```

Libraries register before execution and initialize once on first import after
their dependencies. Declarations include `export`, `import`, `begin`, `include`,
`include-ci`, `include-library-declarations`, and `cond-expand`. Imports compose
`only`, `except`, `prefix`, and parallel `rename`. Variables alias stable locations
and cannot be assigned/redefined through imported names. Conflicts reject the
destination batch; initializer effects already performed remain.

Library `(example state 1)` maps to `example/state/1` with `.sld`, `.scm`, then
`.vile`. Special identifier bytes are percent-encoded. Search uses the caller's
directory, discovering library root, host library paths, then process directory.
Library files contain only declarations, validated as a batch before registration.

`(scheme ...)` catalogs expose implemented standard bindings; `(vile base)`
exposes the combined dialect. `(rnrs ...)` collections use this same library
system. Duplicate names and reserved standard library definitions are errors.

`environment` takes quoted import sets and returns an immutable specifier for
`eval`. `scheme-report-environment 5` has pristine bindings; `null-environment 5`
has syntax only. `interaction-environment` is the mutable root. Datum evaluation
preserves literal sharing/cycles and rejects cyclic executable syntax.

`cond-expand` selects the first matching feature requirement: identifiers,
`and`, `or`, `not`, or `(library (...))`. Unselected branches are not expanded.
Library probes discover declarations without initializing them. `(features)`
returns implementation/platform identifiers without claiming complete-report
conformance.

## System interfaces

`command-line` returns the script name and arguments (interpreter name for REPL
or `-e`). Environment lookups return `#f` for absence and `""` for an empty value.
System strings must be UTF-8; OS names/paths reject NUL. Hosts can supply copied
`Options.arguments` and `Options.environment` snapshots, including empty ones.

`file-exists?` / `delete-file` use process-relative paths. `current-jiffy` is a
per-VM monotonic nanosecond count; `jiffies-per-second` is 1,000,000,000.
`current-second` uses OS TAI when available, otherwise UTC plus 37 seconds.
`Options.tai_utc_offset` overrides it; the fallback offset needs maintenance
when leap seconds change.

`exit` runs outstanding winders and managed cleanup; `emergency-exit` skips user
winders. Omitted status/`#t` means zero, `#f` means one, and exact integers supply
the requested status. Embedded hosts receive `ExitRequest{status, emergency}`
by default and may keep using the VM. Native callbacks must propagate it.

`Options.exit_handler` has type `fn (mut scheme.VM, scheme.ExitRequest) !`.
The CLI selects `scheme.terminate_process`, which uses the low eight status bits
and immediate OS termination for emergencies. Emergency termination skips
buffered flushing. Managed custom closers run on the exiting Scheme machine;
closer continuations retain pending cleanup, and a closer may supersede status.
A winder's continuation jump can cancel/resume a normal exit. Host cancellation
and exhausted budgets still abort cleanup evaluation.
