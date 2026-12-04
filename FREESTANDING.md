# Freestanding builds

Vile's freestanding build uses the same language, libraries, and host API.
It requires V's freestanding arena, TLS, portable math, descriptor, and
synchronization support, plus the [normal toolchain APIs](README.md#build-and-run).

```sh
v -cc clang -freestanding -gc none -o vile main.v
./vile -s -e '(+ 20 22)'
./vile -v -e '"hello " + "λ"'
```

`-prod` is optional.

| Target | Linkage |
|---|---|
| Linux AMD64 / ARM64 | Static ELF without libc or an ELF interpreter |
| macOS AMD64 | Raw Mach-O without libSystem, dyld, or imported runtime symbols |
| macOS ARM64 | Retains libSystem for startup and platform services |

File ports use V's descriptor APIs; syscall-only math uses its portable kernels.
V callbacks and arena-managed embedding remain available. With `-gc none`, keep
values within their owning arena, and copy exported results before freeing it.
See [arena lifetimes](docs/resources.md#gc-free-host-regions) and the
[host example](examples/arena_host/main.v).

## Integration check

Run with a hosted compiler on the target platform:

```sh
v -gc none freestanding_test.v
```

The test builds debug and production CLI/host programs, checks runtime results,
file I/O, bounded allocation recovery, arena resets, and executable linkage.
Linux checks reject dynamic dependencies. macOS AMD64 checks reject loader/dylib
commands and imported runtime symbols. Standalone checks remain active under
`-prod`.

## Cross-compilation

Use a target C toolchain and its arithmetic runtime. Drivers exposing
`-print-libgcc-file-name` are queried with the target compile/link flags.
Otherwise supply the target runtime with `-ldflags`. That runtime must itself
work without hosted services such as libc's stack protector.
