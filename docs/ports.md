# Ports and I/O

Ports belong to their VM. Operations check direction, textual/binary mode,
open state, and reentry. `current-input-port`, `current-output-port`, and
`current-error-port` are parameters; `parameterize` restores them across returns
and continuation transfers. Initial textual ports share process stdio.

## Text and binary operations

Text procedures include `read`, `read-char`, `peek-char`, `char-ready?`,
`read-line`, `read-string`, `write`, `display`, `write-char`, `write-string`,
`newline`, and `flush-output-port`. String ranges count Unicode characters.
`read-line` recognizes LF, CR, and CRLF and excludes the terminator.

Binary procedures include `read-u8`, `peek-u8`, `u8-ready?`, `read-bytevector`,
`read-bytevector!`, `write-u8`, and `write-bytevector`. Bytevectors are fixed-size;
constructors/copies are mutable and source literals are immutable. UTF-8
conversion is explicit: `string->utf8` indexes characters, `utf8->string` indexes
bytes and rejects invalid encoding.

`(vile io ports)` / `(rnrs io ports)` add port-first `get-*` / `put-*` APIs:

| Binary | Textual |
|---|---|
| `get-u8`, `lookahead-u8` | `get-char`, `lookahead-char` |
| `get-bytevector-n`, `get-bytevector-n!` | `get-string-n`, `get-string-n!` |
| `get-bytevector-some`, `get-bytevector-all` | `get-string-all`, `get-line`, `get-datum` |
| `put-u8`, `put-bytevector` | `put-char`, `put-string`, `put-datum` |

Optional `put-*` ranges use start/count. Base `write-*` ranges use start/end.
`get-line` stops at LF only. `*-all` reads through EOF; `*-some` returns an
available chunk after the first successful read. Empty reads return EOF, while
zero-count requests return empty results/zero without reading. `port-eof?` may
request input but leaves the next valid byte/character unconsumed.

## Borrowed V streams

`vm.input_port(reader, read_size: 4096, binary: false)!Value` and
`vm.output_port(writer, binary: false)!Value` borrow `io.Reader` / `io.Writer`.
Use `set_input_port`, `set_output_port`, and `set_error_port` for defaults.
Closing the Scheme wrapper releases its interface without closing the host
resource. Keep that resource and its allocator alive while used.

Readers must consume borrowed destinations synchronously without retaining or
resizing them. Short reads work; zero or EOF means permanent end. Use
`read_size: 1` if an interactive Reader waits for the entire requested buffer.
Writers consume borrowed bytes before returning; positive short writes are
retried. Reentry may use another port, and control-transfer errors must propagate.

Optional host capabilities:

| Interface | Method and contract |
|---|---|
| `OutputFlusher` | `flush()!`; used by explicit flush and close |
| `ReadyReader` | `read_ready(mut bytes []u8)!int`; nonblocking, −1 unavailable, 0 EOF, positive count |
| `PortPositionGetter` | `port_position()!i64`; underlying byte cursor |
| `PortPositionSetter` | `set_port_position(i64)!`; preserve cursor on failure for continued reads |

Without readiness capability, queries can use already buffered data/known EOF;
otherwise they report unsupported operation. Owned-file/stdin nonblocking
readiness requires POSIX. Serialize access to shared input resources.

Public V methods include `read`, `read_char`, `peek_char`, `read_line`,
`read_string`, `read_u8`, `peek_u8`, `read_bytevector`, `read_bytevector_into`,
`read_bytevector_some`, `read_string_into`, `write_u8`, `write_bytevector`, and
`flush_output_port`.

## Memory ports

`open-input-string` / `open-input-bytevector` snapshot their inputs.
`open-output-string` / `open-output-bytevector` accumulate output;
`get-output-string` / `get-output-bytevector` return independent mutable snapshots,
including after close. Matching V methods use underscores.

```scheme
(parameterize ((current-output-port (open-output-string)))
  (write-string "Aλ😀Z" (current-output-port) 1 3)
  (get-output-string (current-output-port))) ; "λ😀"
```

The selected I/O collections also provide `open-string-input-port` and
`open-bytevector-input-port` (optional transcoder). `open-string-output-port` /
`open-bytevector-output-port` return a port and zero-argument extractor:

```scheme
(define-values (out take) (open-string-output-port))
(put-string out "Aλ")
(take) ; "Aλ"; resets accumulated output
(put-string out "B")
(take) ; "B"
```

Extraction works after close and resets position to zero. Retain the port's
allocator if output storage transfers into the result. The ordinary `get-output-*`
APIs take snapshots without clearing it.

`call-with-string-output-port` / `call-with-bytevector-output-port` return
accumulated output and discard callback results. As with `call-with-port`, an
escape keeps the port open until actual return; replay after a previous close
uses the same closed port.

## Files and cleanup

`open-input-file`, `open-output-file`, and binary counterparts own descriptors.
Output creates or truncates. Output buffers small writes; close attempts both
flush and descriptor release, reporting failures. Boehm finalization is best
effort; explicit close is the deterministic boundary. Arena-owned descriptors
must close before region release.

`call-with-port` and `call-with-input-file` / `call-with-output-file` close when
the callback actually returns and preserve its values. A continuation escape
keeps the port open. `with-input-from-file` / `with-output-to-file` restore
current ports and close on every escape; resuming may select a closed port.
Ordinary host-entry errors close managed files without invoking user winders.

The selected constructors `open-file-input-port`, `open-file-output-port`, and
`open-file-input/output-port` accept filename, file-options, buffer-mode, and
transcoder. Without a transcoder they are binary. Arguments validate before
opening/truncating. V equivalents take `FilePortOptions`.

Default output creation fails if the file exists. `(file-options ...)` accepts
`no-create`, `no-fail`, and `no-truncate`. `no-create` requires an existing file;
`no-fail` permits one. Accepted files truncate unless `no-truncate` is present,
which starts at zero without appending. Input ignores these options' effects.

Buffer modes are `block` (default), `none`, and `line`. Unbuffered input requests
one byte while retaining decoding lookahead. Line output flushes after a write
containing LF, including transcoded LF; line input uses block read-ahead.
Memory and borrowed output report `none` even if the host buffers internally.
`output-port-buffer-mode` works after close.

`standard-input-port`, `standard-output-port`, and `standard-error-port` create
fresh binary wrappers independent of current-port parameters. Close leaves the
process resource usable by other wrappers. Each wrapper owns its lookahead;
shared C read-ahead is preserved. Windows binary output uses descriptor duplicates
without changing process output mode.

## Positions and duplex ports

`port-has-port-position?` / `port-has-set-port-position!?` query capability;
`port-position` / `set-port-position!` use it. Memory ports, seekable owned files,
and capable host/custom streams are supported. Query the actual port before
seeking, especially through a transcoder.

Binary positions are nonnegative byte offsets. Input accounts for unread
lookahead; output accounts for pending writes and flushes before seek. Sparse
memory output fills gaps only when a later nonempty write extends storage.
Text positions are opaque tokens for the same port, retaining reader case/source
state. String-output tokens address character positions rather than byte widths.

Combined ports expose independent open-direction predicates and
`close-input-port` / `close-output-port`. Native combined files coordinate a
shared cursor; borrowed V duplex resources retain independent input/output.
Custom duplex streams support optional position callbacks and half-close.

## Custom Scheme ports

Six `make-custom-*` constructors cover binary/textual input, output, and
input/output. Read/write callbacks run on the current Scheme machine and can
capture continuations. They receive a buffer, start, and count and return the
number transferred. Position and close callbacks may be `#f` where optional.
Callbacks must belong to this VM; operations on the same busy port are rejected.

Custom binary/textual duplex ports, datum I/O, attached transcoders, positions,
and half-close are supported. Continuation replay preserves operation state and
does not repeat a physical close already attempted. See the constructors in
[port_custom.v](../scheme/port_custom.v) and the
[custom-port tests](../scheme/port_custom_combined_test.v) for callback examples.

## Codecs and transcoders

`latin-1-codec`, `utf-8-codec`, and `utf-16-codec` produce immutable options.
`make-transcoder` defaults to native EOL and `replace`; `native-transcoder`
selects UTF-8. `bytevector->string` / `string->bytevector` apply whole-value
conversion. V hosts have `codec_value`, `transcoder_value`, `as_codec`, and
`as_transcoder`.

EOL styles are `lf`, `cr`, `crlf`, `nel`, `crnel`, `ls`, and `none`. `none`
preserves scalars; other input styles normalize supported line endings to LF.
Output expands LF to the chosen ending. U+2029 is ordinary content. Error modes
are `ignore`, `raise` (`EvalError`), and `replace` (U+FFFD on Unicode input,
`?` on unencodable Latin-1 output).

UTF-8 preserves an initial U+FEFF and emits no signature. UTF-16 consumes an
initial BOM or defaults to BE; output is BOM-free BE. Thus a leading U+FEFF is
not always roundtrip-preserving. Malformed input is consumed before raising,
leaving following valid units available. These replacement policies differ from
strict `utf8->string`.

`transcoded-port` transfers a binary port's resource/unread data to a textual
port and closes the old handle. Failed validation leaves it usable.
`port-transcoder` returns options, including after close, or `#f` if unattached.
Closing the new port follows the underlying resource's ownership. Output failures
retain the unsent encoded suffix for retry; they do not replay the unencoded
remainder of the failed write.

## Typed bytevector access

`(vile bytevectors)` / `(rnrs bytevectors)` provide signed bytes, generic integer
access, endian-aware 16/32/64-bit and IEEE access, integer/list conversions, and
UTF-16/32 conversion. Explicit-endian access may be unaligned; native access
requires width alignment. Stores validate completely before writing.

The base dialect keeps unsigned `make-bytevector` fills, destination/source/
start/end `bytevector-copy!`, and strict UTF-8 conversion. Those three names are
omitted from the selected R6RS collection. `bytevector-fill!` accepts −128..255.

`string->utf16` / `string->utf32` default to BE without a BOM. Decoders take a
fallback byte order; an initial BOM overrides it unless the mandatory argument
is true. Invalid/incomplete input is replaced. No normalization is implicit.
