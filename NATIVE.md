# Native execution

The optional native backend compiles eligible bytecode to C for repeated work.
It currently targets hosted macOS builds with Clang. Build with the
[required V toolchain](README.md#build-and-run):

```sh
v -no-parallel -cc clang -prod -d vile_native -o vile-native main.v
./vile-native --native program.scm
./vile-native --native program.vile
```

Without `--native`, execution uses the interpreter. A cache miss invokes Clang
on first use, so compilation can outweigh any execution savings for short work.

## Embedding

Build the host with `-d vile_native` and run synchronous work through
`vm.with_native_execution(work)`. The callback has type
`fn (mut scheme.VM) !scheme.Value`. Set `Options.max_steps` and `max_frames` to
zero. The scope closes code handles and frees its private arenas on return or
error.

Bounded VMs, cancellation, arena-usage controls, file/compiler budgets, borrowed
allocation owners, and configured step/frame limits use the interpreter.
Unsupported graphs also fall back to it.

## Eligible work

Native graphs support checked integer and floating-point arithmetic, comparisons,
integer division/remainders, guarded procedure calls, private binding helpers and
named loops. Eligible private `call-with-values` and `dynamic-wind` callbacks can
run without allocating callback closures.

Arguments, bindings, captured procedures, ownership, and alias relationships are
checked before entry. Binding or protocol changes invalidate cached guards.
Captured scalar updates are staged until success. Overflow, unsupported results,
or exhausted private storage replay the original call in the interpreter.
A plan that fails during execution stays disabled for the rest of the scope.

| Data | Support and limits |
|---|---|
| Scalars | Integers, binary64 reals, booleans, empty list, unspecified values; checked staged capture updates |
| Lists | Proper integer-list inputs copied to a private pool shared with private `cons`; 4,096 cells; private pairs cannot escape |
| Vectors | Borrowed indexed reads/writes, length, nested vector handles; bounds and readonly checks |
| Bytevectors | Borrowed length/u8 reads/writes; exact byte values in `0..255` |
| Strings/characters | Borrowed string length/index reads, character conversion, and synchronous returns; string publication into vectors uses the VM |

Vector and bytevector writes share a 1,024-destination journal. Repeated writes
to the same destination use one entry. Failure rolls back writes before replay.
Returning a private list, storing unsupported captures, continuations, and other
unsupported control paths use the VM.

Floating-point evaluation keeps the interpreter's fold order and disables
multiply/add contraction. Mixed comparisons retain exact integer boundaries.
Fractions, large exact results, and unsupported conversions use the interpreter.
Native calls have no separate instruction ceiling.

`vm.native_execution_stats()` counts successful calls and executed fallbacks;
entry rejections are excluded. `vm.native_compilation_stats()` reports disk-cache
hits and source compilation attempts. These counters do not measure instruction
coverage.

## Compiled-code cache

The cache is `$XDG_CACHE_HOME/vile/native-v1` or `~/.cache/vile/native-v1`.
Set `VILE_NATIVE_CACHE` to a private directory, or `off` to disable persistence.
The directory must belong to the current user with no group/other access.
Unusable entries are rebuilt. There is no automatic eviction.

Entries contain compiled code, without captured values or VM pointers. Keys
include source, ABI, compiler/version, platform, flags, and compiler environment.
Files are hash-checked and published atomically. Live guards and captures are
rebuilt for each invocation.

Custom `CPATH`, `C_INCLUDE_PATH`, `CPLUS_INCLUDE_PATH`, `OBJC_INCLUDE_PATH`, or
`SDKROOT` disables persistent reuse because header contents are not tracked.
Remove an unused cache directory to reclaim its disk space.

## Benchmarks

The [runtime comparison](bench/native/README.md) has 24 workloads; the
[window-manager model](bench/wm/README.md) has twelve. They report prepared,
first-call, and whole-process times separately. Historical results live beside
the harnesses; they describe those snapshots, rather than current performance.
See [benchmark practice](docs/development.md#benchmarks) before running them.
