# Memory and execution limits

Each VM is used on one host thread at a time. Its values, errors, callbacks,
and saved continuations must retain valid allocation owners.

## Execution budgets

```v
mut vm := scheme.new_with_options(scheme.Options{
    max_steps: 1000000
    max_frames: 10000
    max_expansions: 10000
})!
```

These are embedding defaults. Zero disables a budget; negatives are rejected.
Steps count VM instructions/applications, excluding parsing, compilation, and
primitive/native work. Reentrant public entries have their own budgets; Scheme
`eval`, `load`, and library initialization share their calling machine's budget.
Macro expansion has a separate counter. Syntax/compiler/printing nesting also
has checked limits, generally 512.

Execution budgets do not bound elapsed time or memory. The CLI defaults to
unlimited steps/frames and exposes `--max-steps`.

## GC-free host regions

With `-gc none`, push a V `arena.Arena` before constructing a VM and keep it
active during evaluation and formatting. See the runnable
[arena host](../examples/arena_host/main.v):

```sh
v -cc gcc -gc none run examples/arena_host
```

Export results in this order:

1. Evaluate and format while the region is alive.
2. Pop it to restore the host allocator.
3. Copy required strings/data into that allocator.
4. Reset/free the region after all users have finished.

Copying `Value`, `IError`, or a container of handles does not copy the referenced
graph. Owned accessors such as `as_string()` and `as_big_integer()` can export
snapshots after the pop and before the free. Nested host arenas require another
copy if the outer arena will also be released. A persistent VM needs GC or a
host lifetime strategy; arenas do not collect individual unreachable objects.

Keep borrowed streams, captured V state, and asynchronous context machinery
alive for all users. A host container that grows inside the region can acquire
arena-backed storage even if it was created earlier. Reserve outside, use fixed
storage, or export retained contents after popping. Threads do not inherit an
active arena. Avoid first initializing host global caches or capturing-closure
bookkeeping in a short-lived VM arena.

Durable VM growth needs a retained allocation owner. Builtin GOOPS initializes
lazily through the VM's captured allocator; keep that allocation domain alive.
Do not assume arbitrary published values allocated in a borrowed caller region
will survive its destruction.

Bulk memory cleanup does not flush output or close descriptors. Explicitly close
owned ports before reset. Managed `with-input-from-file` /
`with-output-to-file` extents close on escape; `call-with-input-file` /
`call-with-output-file` keep ports open across a continuation escape until actual
return. Borrowed ports do not close host resources.

## Bounded VMs

```v
import arena
import scheme

fn main() {
    mut vm := scheme.new_bounded(scheme.Options{}, arena.ChunkLimits{
        max_live_bytes: 32 * 1024 * 1024
    })!
    defer { vm.close() or { panic(err) } }
    answer := vm.eval('(+ 20 22)')!
    assert answer.as_integer()! == 42
}
```

`new_bounded` owns an arena. Its hard backing-chunk limits include initialization,
parsing, compilation, evaluation, and nested scratch arenas. `chunk_usage()`
reports live/peak/cumulative successful reservations, including chunk headers
and retained capacity. Allocator metadata, explicit C/foreign allocations, and
other threads are outside those totals.

Use `eval`, `eval_alt`, `call`, or `run(EvaluationFn)` on the handle. Values and
ordinary errors belong to its arena until `close()`.

Denied chunks return `ResourceLimitRequest` with kind `.vm_chunk_bytes`;
physical allocation failure uses `.vm_allocation`. Recovery covers reader/host
identifier work, unpublished compilation/conversion, activation/frame reservation,
primitive application, and ordinary variable publication. Earlier bindings and
saved closures can remain usable within the remaining budget.

Some interrupted mutations and arbitrary native callback failures disable the
handle and close owned descriptors. Partial GOOPS bootstrap allocation failure
also disables it to avoid retrying over published metadata. Call `close()` to
release it. Successful reservations still count toward cumulative limits.

## Host cancellation

`VM.with_context[T](mut ctx T, work EvaluationFn)!Value` accepts V's context
protocol: `done() chan int` and `err() IError`. `EvaluationFn` is
`fn (mut scheme.VM) !scheme.Value`.

```v
import context
import scheme
import time

fn main() ! {
    mut background := context.background()
    mut ctx, cancel := context.with_timeout(mut background, 100 * time.millisecond)
    defer { cancel() }
    mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0 })!
    vm.with_context(mut ctx, fn (mut vm scheme.VM) !scheme.Value {
        return vm.eval('(let loop () (loop))')
    }) or {
        if err is scheme.CancellationRequest {
            println(err.msg())
            return
        }
        return err
    }
}
```

Cancellation returns `CancellationRequest` with the context error in `.reason`.
Checks run before host work, at public execution entries, between instructions,
and after successful work. A callback error takes precedence over the final
check. Parsing, compilation, blocking I/O, and native work cannot be interrupted
while running; deadlines are cooperative.

Nested scopes check all active parents. Native reentry inherits the chain;
saved Scheme continuations use the controls active when invoked. An inner
cancellation can be caught by an uncanceled outer scope. Previous controls
restore on every returned path.

The context is borrowed live until work returns; keep its stable done channel
and error state valid and synchronize concurrent updates. Cancellation threads
signal the context rather than accessing the VM. For `-gc none`, create contexts,
channels, timers, and cancel callbacks outside the VM arena. `cancel()` does not
prove timer/propagation goroutines have stopped using their storage.
See [the context host](../examples/context_host/main.v).

## Cooperative arena usage

`with_arena_usage_limit(region &arena.Arena, limit i64, work EvaluationFn)`
samples absolute `region.used()`. The target must be the current innermost arena
on entry and remain alive. Zero adds no new limit; negatives are invalid.
Existing usage and controller setup count. Equality is allowed; an observed
excess returns `ArenaUsageLimitRequest` with scalar `.limit` and `.used`.

Checks occur at the same boundaries as cancellation. A single parse, arithmetic
operation, or callback can overshoot. Nested arenas, other allocators, reserved
capacity, mapped memory, and OS handles are excluded. A transient allocation
that shrinks between polls can go unobserved. Polling cost depends on the target
arenas' chunk counts. This is a sampled threshold, not a hard cap or peak counter.

Scopes do not push/pop/reset/free the target. Parents remain active beneath
children; the innermost triggered control wins. See
[the usage host](../examples/arena_usage_host/main.v) for exporting diagnostics
before region release.

Cancellation and usage aborts preserve earlier side effects. They skip user
Scheme winders but close private managed file extents and discard entry-local
dynamic bindings. Management operations such as lookup and closing ports remain
available for cleanup. Propagate requests using `is_control_transfer(err)`.

## Owned file quotas

`Options.max_open_files` is optional: absent means unlimited, zero forbids owned
descriptor acquisition. Text/binary/combined file constructors reserve before
opening or truncating; failed construction rolls back the charge. Wrappers and
duplex halves share one stream charge, released on close even after flush failure.

Source reads for files, loads, includes, libraries, and feature probes reserve
transiently and release before parsing/execution. Standard streams, memory/custom
ports, borrowed V streams, and direct native file operations are excluded.
Rejected reservations return `ResourceLimitRequest` with kind `.open_files` and
`.limit`, `.used`, `.requested`. Retained ports can be closed before retrying.

## Compiler list allocation limits

`Options.compile_list_limits` accepts `CompileListLimits` with optional
`max_live_bytes` and `max_total_bytes`. Zero allows only empty decoded lists.
The counters cover decoded `NodeId` list payloads, excluding source, maps, arena
headers, and other compiler/runtime memory. Nested compilation shares counters;
leaving compilation releases live charges. Total usage lasts for the VM, starting
after builtin initialization.

`compile_list_usage()` returns live/peak/total bytes when enabled.
`ResourceLimitRequest.kind` identifies `.compile_list_live_bytes`,
`.compile_list_total_bytes`, or `.compile_list_allocation`.
