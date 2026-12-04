# Vile syntax

Vile syntax uses calls, infix operators, and braces over the same language as
Scheme. `.vile` files select it automatically; `-v` / `--vile` forces it for
other CLI input. Hosts use `VM.eval_alt`.

## Calls and bindings

```text
answer := 20 + 22
answer = answer + 1
square(x) := x * x
square(7) ; 49
map(fn(x) { x * x }, list(1, 2, 3))
```

`:=` defines a variable or procedure. `=` updates the nearest existing binding;
an unbound target is an error. To replace a procedure, assign a function literal:
`square = fn(x) { x + x }`. Chained definitions/assignments are rejected.
Calls accept comma-separated arguments and an optional trailing comma.

`fn(x) { ... }` constructs a function; `fn() { ... }` takes no arguments.
Dotted parameters such as `fn(first . rest) { rest }` collect a rest list.

A bare procedure name used as a standalone expression calls it with no arguments.
Data names return their values. Arguments and assignment values remain references:
`map(f, xs)` passes `f`, and `g := f` stores it. Use `values(f)` to inspect a
procedure without calling it. An explicit call's result is never called implicitly.

## Operators

From strongest to weakest:

| Operators | Meaning |
|---|---|
| Unary `+ - !` | Sign, `not` |
| `* / %` | Multiplication, division, `remainder` |
| `+ -` | Addition/subtraction; `+` also joins strings |
| `< <= > >=` | Ordering |
| `== !=` | Equality/inequality |
| `&&` | Short-circuit `and` |
| `||` | Short-circuit `or` |
| `:= =` | Definition, assignment |

Binary operators associate left. Write `a < b && b < c` for a chained
comparison. Arithmetic uses Scheme's exact numeric tower and ordinary procedure
bindings. String addition requires all operands to be strings.

Hyphens belong to names: write `a - b` for subtraction; `a-b` is an identifier.
Operator characters otherwise delimit names, with recognized spellings such as
`let*`, `call/cc`, `char<=?`, `string->list`, and `set!`. Bar other names that
contain operators, for example `|cons*|(1, 2, list(3))` or `|floor/|(-5, 2)`.
Explicit numeric prefixes and complex literals retain Scheme spelling; ordinary
`8/4/2` means `(8/4)/2`.

A conditional can select an infix procedure:

```text
x if flag { + } else { - } y
```

It binds at the addition level and evaluates the selector, left operand, then
right operand once each.

## Blocks and control flow

```text
make-counter(start) := {
  count := start
  fn() {
    count = count + 1
    count
  }
}

sign(n) := {
  if n < 0 { -1 } else if n == 0 { 0 } else { 1 }
}

total := 0
for(i := 0, i < 5, i = i + 1) {
  total = total + i
}
```

Braces group expressions separated by newlines or commas. Their last expression
is the result; an empty block or final declaration returns unspecified. A plain
block lowers to `begin` and adds no scope. Procedure/binding bodies allow
interleaved declarations: local names have body-wide scope, initializers run in
source order, and reading an uninitialized local fails.

Statement-style `if` branches and loop bodies have local declaration scopes.
`if` evaluates one branch; without `else`, a false condition returns unspecified.
`while` checks before each iteration. Only `#f` is false, including in conditions.

`for(init, condition, step)` requires all three expressions; use `{}` for an empty
initializer or step. Header declarations belong to the loop. Each body iteration
has fresh locals, while closures over a header variable share its location.
The step cannot see body locals. Both loop forms return unspecified.

| Form | Effect |
|---|---|
| `break` / `break()` | Leave the nearest loop, skipping the rest of its body and steps |
| `continue` / `continue()` | Start the nearest loop's complete step sequence, then test again |
| `return(value)` | Leave the nearest procedure, preserving all values from its operand |
| `return` / `return()` | Leave the procedure with an unspecified result |

Binding scopes are transparent to these controls. Procedures, named `let`, and
delayed expressions block a break/continue from reaching an outer loop. A return
cannot cross a delay boundary. Dynamic parameters restore on exit; saved
continuations retain their original targets. A continue inside a step restarts
all steps, discarding partial arguments and preserving explicit mutations.

Scheme spellings `(break)`, `(continue)`, and `(return value)` are available too.
These shadowable forms are exported by `(vile base)`.

`fn`, `if`, `while`, and `for` are contextual: without a following body,
`fn(...)`, `if(...)`, and the others remain ordinary calls. Keep an unparenthesized
condition on the keyword's line. Parenthesize unary-sign or vector-literal
conditions and conditionals within larger infix expressions. In the REPL, keep
`{` on the header's line and `else` on the preceding `}` line.

## Vectors, grouping, and data

```text
xs := [[1, 2], [3, 4]]
xs[1][0] = 42
xs[1][0] ; 42

lambda((x,), x * x)(7)
let((x(20), y(22)), x + y)
define(collect(first . rest), rest)
```

`xs[i]` and `xs[i] = value` call `vector-ref` and `vector-set!`. Each operand
is evaluated once in vector/index/value order. Put a separate vector literal on
a new line: `f() [i]` indexes `f()`'s result.

`(expression)` groups. `(a, b)` is a syntax list, `(x,)` a singleton syntax list,
and `()` an empty list. This notation supplies formal lists and binding groups.
`[a, b]` evaluates elements into a mutable vector; under quote/quasiquote it is
vector data. Quoted parentheses always denote lists, so `'(x)` is a singleton.
`#(...)` also accepts comma-separated vector data.

Strings, booleans, characters, quote prefixes, reader directives, and `;` comments
keep their Scheme meanings. At an element's start, `,x` and `,@xs` mean unquote
and splicing; after an element, commas separate arguments.

A complete top-level/block line ends its form. Parentheses, brackets, or a
trailing operator continue an expression. Runtime `read` consumes Scheme data;
`load` selects source syntax by filename.

See [functions](../examples/alt/functions.vile),
[control flow](../examples/alt/control.vile), and the
[paired frontend fixtures](../scheme/testdata/frontends/README.md).
