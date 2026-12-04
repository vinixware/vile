# Lexer and reader APIs

These modules parse source without evaluating it. The CLI exposes them through
`--tokens` and `--read`; `.vile` or `--vile` selects the alternate frontend.
`--read` prints lowered Scheme datums.

## Lexer

```v
import lexer

source := '(+ 12 3)'
mut scanner := lexer.new_scanner(source)!
for {
    span := scanner.next()!
    println('${span.kind} ${span.start}..${span.end}')
    if span.kind == .eof { break }
}
```

The scanner returns `TokenSpan` by value without building an array or copying
spellings. `span.text(source)` requests owned text. `lexer.tokenize(source)`
collects tokens with spellings and one final EOF.

Offsets are zero-based UTF-8 bytes with half-open ranges. Lines/columns start
at one; columns count bytes and tabs count as one column. CR, LF, and CRLF each
count as one line break. EOF can be requested repeatedly. Discard a scanner after
a lexical error.

Identifiers and numbers keep source spelling. Meaning, numeric conversion, case
folding, and escape decoding belong to later stages. `LexError` carries offset,
line, column, and message. Invalid UTF-8 fails scanner construction. Collection
returns no partial token array; the CLI may already have printed preceding tokens.
See [reader syntax](language.md#reader-syntax) for accepted notation.

GCC/Clang builds use bounded SIMD scanning where available, including runtime
CPU selection for long identifiers. Other compilers/targets retain scalar paths.
`-d vile_scalar` disables SIMD for comparison; no CPU-specific flags are required.

## Reader

```v
import reader

doc := reader.read_all("'(a . b) #(1 2)")!
first := doc.forms[0]
node := doc.arena.node(first)!
println(node.kind)
println(doc.arena.write(first)!) // (quote (a . b))
```

`read_all` reads Scheme; `read_alt` reads Vile syntax and lowers to the same
flat arena with original locations. A document owns source, nodes, vector-element
IDs, a line index, and top-level form IDs. Retain the document while using its
source-backed data. The completed arena is read-only.

Access nodes through `arena.node(id)`. Pair links and vector elements use node
IDs. Node zero is a source-free empty-list sentinel; explicit `()` has its own
node/span. `symbol_name`, `boolean_value`, `character_value`, and `string_value`
decode atoms. Numeric conversion belongs to the runtime.

`arena.write(id)` returns owned Scheme datum text, expanding quote abbreviations,
folding symbols, and normalizing proper-list tails. Flat lists parse/print
iteratively; compound nesting has a checked limit of 512 (root depth zero).

`ReadError` carries a location and an `incomplete` flag for unfinished input.
Lexical errors keep their type. No partial document is returned.
`reader.failure_state(err)` exposes consumed reader state separately from the
diagnostic location, useful for streamed input.

See [benchmark commands](development.md#frontend-and-allocation-benchmarks).
