# Embedding Vile in V

The `scheme` module parses, compiles, and evaluates source independently of the
CLI. Use `import scheme` within this checkout or `import vile.scheme` from
another project. Add the checkout's parent and module root to V's search path:

```sh
v -cc gcc -path '/path/to/parent|/path/to/parent/vile|@vlib|@vmodules' run host.v
```

Use the [required toolchain](../README.md#build-and-run).

## Evaluation and bindings

```v
import scheme

fn main() {
    mut vm := scheme.new()
    vm.eval('(define (square x) (* x x))') or { panic(err) }
    square := vm.lookup('square') or { panic(err) }
    result := vm.call(square, [scheme.integer(7)]) or { panic(err) }
    println(result.as_integer() or { panic(err) }) // 49
}
```

| Entry | Input and result |
|---|---|
| `eval(source)` | Scheme source; last result |
| `eval_alt(source)` | Vile source; last result |
| `eval_file(path)` | `.vile` selects Vile; other suffixes select Scheme |
| `eval_file_as(path, .scheme)` / `.vile` | File with an explicit frontend |
| `eval_value(datum, environment)` | Datum evaluated in an environment specifier |
| `call(procedure, args)` | Call using `Value` handles |
| `define(name, value)` / `lookup(name)` | Root bindings |
| `register(name, callback)` | Native procedure binding |

Methods return V results (`!`). Definitions persist between calls. Input is
parsed completely before evaluation; a reader failure runs nothing. Forms then
compile and execute in order. A later error preserves earlier effects. Empty
input returns unspecified; `Value.as_values()` exposes zero, one, or several
results.

Scheme and Vile entries share bindings, procedures, libraries, and limits.
A VM must be used serially. Procedures, continuations, ports, and other VM-owned
objects cannot execute in a different VM. Plain data may be shared if its
allocator stays alive; synchronize shared mutation across threads.

## Reader state and names

Each ordinary source/file entry starts with case folding. For source fragments,
retain a `SourceReadState`:

```v
mut state := scheme.SourceReadState{}
vm.eval_with_read_state('#!no-fold-case (define MiXeD 42)', .scheme, mut state)!
value := vm.eval_with_read_state('MiXeD', .scheme, mut state)!
assert value.as_integer()! == 42
```

`.auto` without a filename means Scheme. Successful parsing commits its final
mode even if execution fails. Fatal parsing commits the consumed state;
incomplete input keeps the initial state for retry. `reader.failure_state(err)`
exposes the consumed offset/mode and `failure_cause(err)` unwraps a nested cause.

Host binding and symbol APIs accept source identifier spellings. Pass
`fold_case: false` to preserve case. Bars/hex escapes represent empty, spaced,
or NUL-containing names. `InputOptions.fold_case` sets a borrowed input port's
initial mode; later directives persist across reads.

## Native functions

```v
fn double(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
    scheme.check_arity('double', args.len, 1, 1)!
    plus := vm.lookup('+')!
    return vm.call(plus, [args[0], args[0]])
}
```

Register with `vm.register('double', double)!`. Callbacks may capture host state,
return V errors, and reenter the same VM. Argument arrays are borrowed: clone
the container if retaining it, and keep every payload's allocator alive.
`scheme.values(items)` returns multiple results, copying the container.

Continuations capture Scheme state, rather than V stack frames. A host may save
and invoke one repeatedly. Escaping an active parent entry unwinds reentrant
callbacks through a control-transfer error. Propagate such errors unchanged;
`scheme.is_control_transfer(err)` recognizes continuations, exits, cancellation,
and resource requests. The `!` operator already propagates them.

See [examples/embed](../examples/embed/main.v).

## Values and lifetime

`Value` is a copyable handle. Scalars are inline; compound values share payloads.
Constructors include `integer`, `real`, `rational`, `string_value`, `symbol`,
`keyword`, `cons`, `list`, `vector`, `bytevector`, and `values`.
`Value{}` is unspecified.

`as_string`, `symbol_name`, `keyword_name`, `vector_items`, `list_items`, and
`bytevector_items` return independent strings/containers. Elements in copied
containers still share compound payloads. Pairs, vectors, bytevectors, and
strings have mutable locations; source literals reject mutation. `eval` retains
source needed by closures, so the caller may release its original input.

`integer_from_big` and `rational_from_big` snapshot caller limbs. `as_big_integer`
and `as_big_rational` return owned snapshots; `as_integer` and `as_rational` are
checked signed-64-bit accessors. `complex_value` and `as_complex_parts` snapshot
boxed components. See [numeric behavior](../docs/language.md#numbers).

`scheme.write`, `display`, `write_shared`, and `write_simple` return owned text.
The shared forms use datum labels; `write_simple` rejects cycles. These host
formatters do not run GOOPS printers; call the VM's output procedures for that.

With Boehm, handles trace their payloads. With arenas, copying a handle does not
extend its lifetime or export its graph. See [arena ownership](../docs/resources.md#gc-free-host-regions).

## Environments and namespaces

`report_environment(5)`, `null_environment(5)`, and `interaction_environment()`
provide the corresponding Scheme specifiers. Report/null environments are
immutable and cached; report bindings remain pristine after root redefinition.
`environment(import_sets []Value)` builds an immutable imported environment.

For an isolated mutable namespace:

```v
mut vm := scheme.new()
root := vm.interaction_environment()!
state := vm.new_environment()!
vm.import_bindings(state, root, { '+': 'add' })!
vm.eval_in('(define counter 40) (define (next) (set! counter (add counter 1)) counter)', state)!
next := vm.lookup_in(state, 'next')!
assert vm.call(next, [])!.as_integer()! == 41
```

`new_environment()` starts with core syntax and no procedure bindings.
`import_bindings` maps source names to destination names. Imports alias stable
locations, cannot be assigned/redefined through the imported name, and reject
conflicts before changing the destination. Identical repeated imports are valid.

Use `eval_in`, `eval_alt_in`, `eval_file_in`, `define_in`, and `lookup_in` for
namespace entries. Specifiers must belong to this VM. Namespaces persist for
its lifetime; unloading is unavailable.

## Files, errors, and host controls

Host file paths resolve against the process directory. Scheme `load` resolves
against the defining source file, including calls from saved closures.
`add_library_path` and `add_include_path` add search directories. See
[loading and libraries](../docs/language.md#files-and-libraries).

`EvalError` carries message, source path, byte offset, line, and column when
available. Direct lexer/reader errors retain their types; file entries wrap
reader errors with the filename. Expected language errors return V errors.

Use these references for the rest of the host API:

- [Execution limits, cancellation, bounded VMs, and arenas](../docs/resources.md).
- [Host I/O and port ownership](../docs/ports.md).
- [Arguments, environment, time, and exit handling](../docs/language.md#system-interfaces).
- [GOOPS ownership and finalizers](../docs/goops.md#ownership-and-finalization).
- [Optional native compilation](../NATIVE.md#embedding).
