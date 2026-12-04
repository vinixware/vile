# GOOPS

`(vile goops)` provides classes, generic methods, inheritance, slots, and
metaobject protocols. It works in both source syntaxes. Builtin classes and
protocols initialize on first use; each VM has its own mutable bindings/classes.

## Classes and slots

```scheme
(import (vile goops))
(define-class <point> (<object>)
  (x #:init-keyword #:x)
  (y #:init-value 0))
(define p (make <point> #:x 4))
(slot-set! p 'y 7)
(list (slot-ref p 'x) (slot-ref p 'y)) ; (4 7)
```

Use `class-of`, `is-a?`, `instance?`, and class name/superclass/precedence queries
for type inspection. `make-class` constructs classes procedurally; `make` creates
instances. `slot-ref`, `slot-set!`, `slot-bound?`, and `slot-exists?` operate on
slots. `class-slot-ref` / `class-slot-set!` access shared slots through classes.

| Allocation | Storage |
|---|---|
| Default instance | One field per instance |
| `#:class` | One cell shared by the defining class and subclasses |
| `#:each-subclass` | A separate shared cell for each class |
| `#:virtual` | Getter/setter callbacks, without an instance field |

`#:init-value` evaluates once at class definition. `#:init-form` evaluates for
each instance lacking the keyword, or at class definition for shared slots.
Virtual slots require `#:slot-ref` (object) and `#:slot-set!` (object, value);
initialization also uses the setter. Virtual writes return its result.

`#:getter`, `#:setter`, and `#:accessor` create/extend generic slot methods in
the definition's scope. Accessors support generalized assignment:

```scheme
(import (vile setters))
(define-class <counter> ()
  (count #:init-value 0 #:accessor count))
(define c (make <counter>))
(set! (count c) 3)
(count c) ; 3
```

For procedural `make-class`, supply existing generics as getter/setter options.
An accessor may be an accessor generic or a procedure-with-setter wrapping two
generics. Accessors have class `<accessor>`, inheriting `<generic-with-setter>`
and `<generic>`. `make-accessor` creates getter/setter generics. Direct
`make <accessor>` / `make <generic-with-setter>` accept an optional setter,
defaulting to `#f`.

## Generic methods

Use `define-generic`, `define-method`, `make-generic`, `make <method>`, and
`add-method!`. Dispatch chooses the most specific applicable method by class
precedence. Adding the same specializers replaces the earlier method.
`define-method` creates a generic when needed and can retain an existing
ordinary procedure as fallback.

`generic-function-name`, `generic-function-methods`, `method-specializers`,
`method-procedure`, and `method-generic-function` inspect methods.
Methods support fixed/dotted rest arguments. `method*` / `define-method*` add
[optional/keyword formals](language.md#records-and-extended-procedures), with
class specializers on required parameters.

A method's lexical `next-method` calls the next method with current or explicit
arguments. It can escape and retains its original dispatch chain. Implicit
arguments reflect current required/optional bindings and the keyword/rest tail.
A method using next-method exposes `#f` as `method-procedure` and a
`make-procedure` factory that accepts the next callable.

Custom generic subclasses use `compute-applicable-methods` and
`compute-effective-method`; specialized method classes use
`compute-specialized-effective-method`. Factories build chains least-specific
first, and repeated calls cache the completed callable. Method/layout/hook and
related-generic edits invalidate affected caches.

`make-extended-generic` links method sets directionally: parents see descendants;
children see ancestors/descendants, excluding siblings. Shared paths contribute
once and cycles fail. Direct metadata edits affect the next dispatch.
`ensure-generic` / `ensure-accessor` preserve existing methods/fallbacks and
setter relationships when upgrading procedures.

`class`, `method`, `method*`, `standard-define-class`, `define-accessor`,
`define-extended-generic`, and `define-extended-generics` provide convenience
forms. `method` creates an unattached lexical method. The bulk extended form
combines prefixed parent bindings in prefix order.

Instances of `<applicable-struct>` are callable through their inherited
`procedure` slot. They satisfy `procedure?` even before it is bound; calling
then fails. Forwarding cycles are diagnosed.

`primitive-generic-generic` enables/accesses a supported primitive's extension
generic; `enable-primitive-generic!` installs fresh empty generics. Existing
aliases observe extensions. Builtin-domain arguments retain builtin operations;
extended arguments dispatch through methods. Extension points include arithmetic,
ordering, conversion, equality, setters, `write`, and `display`.

## Hooks

| Hook | Arguments and behavior |
|---|---|
| `no-applicable-method` | Generic and argument list; returning retries the application, allowing method installation |
| `no-next-method` | Generic and current/replacement argument list; returns its result directly |
| `no-method` | Explicit protocol hook |
| `slot-missing` read | Class, object, name |
| `slot-missing` write | Class, object, name, new value; default delegates to read hook |
| `slot-unbound` instance | Object |
| `slot-unbound` shared/virtual | Class, object, name |
| Class-slot missing/unbound | Class, name |

Default dispatch/slot hooks raise errors. A returning missing-method hook that
installs no applicable method keeps retrying under the instruction budget.
`slot-bound?` uses hook results; `#f` is bound. `slot-exists?` returns false
without invoking a hook. Hooks run on the Scheme machine with continuation and
multiple-value behavior.

## Reflection and raw construction

`class-direct-slots` and `class-slots` return fresh lists of stable `<slot>`
handles. `class-slot-definition` returns the effective definition or `#f`.
Direct/effective definitions have distinct identity.

`slot-definition-*` queries expose name, options, allocation, getter, setter,
accessor, init keyword/value/form/thunk. Missing procedures return `#f`;
missing init-value/form return the immutable `(unbound)` singleton. Storing that
specific marker makes a slot unbound; an independently constructed `(unbound)`
list is ordinary bound data. `slot-init-function` queries the class initializer.

`make <slot>` records options, using the first repeated keyword. It neither
evaluates init-form nor synthesizes an init-value thunk: supply `#:init-thunk`
for instance/virtual initialization. A class slot can use init-value directly.

```scheme
(define x (make <slot> #:name 'x #:init-thunk (lambda () 42)))
(define <box>
  (make <class> #:name '<box> #:dsupers (list <object>) #:slots (list x)))
(slot-ref (make <box>) 'x) ; 42
```

Prebuilt slots retain direct-slot identity; each defining class computes separate
effective definitions and shared cells. Raw `make <class>` keeps supplied
superclasses and defaults its name to `???`; `make-class` adds `<object>` when
needed.

## Metaclasses, redefinition, and cloning

Constructor protocols are `make-instance`, `allocate-instance`, and `initialize`.
Custom metaclasses can specialize `compute-cpl`, `compute-slots`, direct/effective
slot-definition construction, `compute-get-n-set`, and generated getter/setter
methods. `ensure-metaclass` and `ensure-metaclass-with-supers` resolve compatibility.
Native class/slot/generic/method fields share mutation validation with protocols.

Ordinary `define-class` redefinition replaces the binding while retained class
handles/instances keep their old class. Classes using `<redefinable-class>`
retain identity and rebuild redefinable descendants. Instances migrate lazily
on class, slot, or dispatch operations. Bound fields copy by name; removed slots
disappear and new slots initialize. Shared cells initialize once per rebuilt class.

Migration invokes `change-class` and `update-instance-for-different-class` on the
current evaluator. Hooks may capture continuations/reenter. Errors release the
migration guard but preserve completed updates and side effects; stale layout
publication is rejected. Migration supports native metaobjects and ordinary
object/method role changes while retaining public identity.

`shallow-clone` / `deep-clone` are extensible generics. Generic clones share
method identities. Class clones recompute layout/accessors. Deep instance cloning
preserves cycles/sharing among recursively cloned fields; other data stays shared.

## Ownership and finalization

Classes cannot retain shorter-lived superclasses, slots, replacement classes,
or method specializers. Rejected edits preserve metadata. Retargeted effective
slots must belong to the current mutation domain. Keep every allocation owner
alive while referenced; published objects are subject to [arena rules](resources.md).

Boehm uses weak links for eligible heap registry/dependency targets; warmed
caches retain their recorded dependencies. Arena targets use lifetime tokens;
synchronize lookup with reset/free. These mechanisms do not extend an arena's
lifetime.

A class's `print` slot may hold a procedure taking object and textual output
port. VM `write` / `display` run it on the evaluator; host formatters return
diagnostics without running user code.

Set `instance-finalizer` before allocation to register a callback. At execution
time the class's current callback is used; `#f` disables it. Boehm enqueues work
for the next outer evaluation. Call `vm.finalize_instances()!` before releasing
manually managed instances; this also drains queued work. Registrations run at
most once. After a callback error, a later drain resumes remaining work.
