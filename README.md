# Vile

Vile is a Scheme interpreter written in V, designed for embedding. It has two
source syntaxes: Scheme and a call/infix syntax for `.vile` files. Both use the
same compiler, runtime, and libraries.

The language builds on R5RS with selected R6RS and R7RS features: hygienic and
procedural macros, continuations, exact arithmetic, libraries, Unicode, and GOOPS.
See [language support](CHECKLIST.md) for what is implemented and what remains.

<p>
  <a href="https://github.com/vinixware"><img src="https://divio.city/banners/vinixware.png" width="88" height="31"></a>
  <a href="https://vlang.io/"><img src="https://divio.city/banners/v.png" width="88" height="31"></a>
  <a href="https://vlang.io/"><img src="https://divio.city/banners/libcbusters.png" width="88" height="31"></a>
  <a href="https://www.scheme.org/"><img src="https://divio.city/banners/scheme.png" width="88" height="31"></a>
  <img src="https://divio.city/banners/enbyfurry.png" width="88" height="31">
</p>

## Build and run

Vile currently requires a V toolchain with `strings.Buffer`, scoped arena
allocation (including `arena.Allocator.run`), and `GCWeakReference` for Boehm
builds. A stock V release may lack these APIs; use a compiler and standard
library containing those additions.

```sh
v -cc gcc -prod -o vile main.v
./vile                         # REPL; Ctrl-D exits
./vile program.scm
./vile program.vile
./vile -e '(+ 20 22)'           # 42
./vile -v -e '20 + 22'          # 42
./vile --help
```

Clang is also supported. TinyCC builds use `v -cc tcc -o vile main.v` and select
scalar scanning and portable complex math.

Files ending in `.vile` select Vile syntax; other extensions select Scheme.
`-v` / `--vile` and `-s` / `--scheme` override detection. The REPL, `-e`, and
stdin default to Scheme. Use `-` to read a script from stdin.

The REPL and `-e` print results except unspecified values. Scripts print through
`display`, `write`, and related I/O procedures. Repeated `-e` expressions share
bindings. The REPL accepts multiline input and retains definitions and reader
case state. Errors go to stderr; failed evaluations exit with status 1.

Interpreter options precede the script name; arguments after it belong to the
script. `--` ends option parsing:

```sh
./vile program.scm hello --verbose
./vile -e '(command-line)' -- hello --verbose
```

The CLI has unlimited steps and continuation frames by default.
`--max-steps N` sets a per-evaluation execution budget; zero disables it.
Non-tail recursion still consumes memory. Embedding defaults differ; see
[host limits](docs/resources.md).

## Two syntaxes

Scheme:

```scheme
(define (square x) (* x x))
(map square '(1 2 3)) ; (1 4 9)
```

Vile:

```text
square(x) := x * x
map(square, list(1, 2, 3)) ; (1 4 9)

xs := [1, 2, 3]
for(i := 0, i < vector-length(xs), i = i + 1) {
  xs[i] = square(xs[i])
}
```

Use [the syntax guide](docs/syntax.md) for operators, blocks, loops, and naming
rules. Runnable programs are in [examples](examples).

## Documentation

- [Language reference](docs/language.md): readers, macros, numbers, collections,
  loading, and libraries.
- [Embedding in V](scheme/README.md): evaluation, values, callbacks, and namespaces.
- [Ports and I/O](docs/ports.md): host streams, files, bytevectors, and transcoders.
- [Memory and execution limits](docs/resources.md): arenas, cancellation, and quotas.
- [GOOPS](docs/goops.md): classes, methods, slots, and metaobject protocols.
- [Lexer and reader APIs](docs/frontend.md).
- [Native execution](NATIVE.md) and [freestanding builds](FREESTANDING.md).
- [Tests and benchmarks](docs/development.md).

## License

[GNU GPLv3](LICENSE). Bundled [utf8proc](thirdparty/utf8proc/LICENSE.md),
[libgrapheme](thirdparty/libgrapheme/LICENSE), [Unicode data](tools/unicode/data/LICENSE),
and [Chibi Scheme fixtures](scheme/testdata/CHIBI-COPYING) retain their upstream
licenses.
