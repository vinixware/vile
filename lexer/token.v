module lexer

// TokenKind describes lexical syntax, not evaluation. For example, + and if are
// identifiers; the reader and evaluator decide what their bindings mean.
pub enum TokenKind {
	lparen
	rparen
	vector_start
	quote
	quasiquote
	unquote
	unquote_splicing
	dot
	identifier
	boolean
	number
	character
	string_literal
	eof
	bytevector_start
	datum_comment
	label_definition
	label_reference
	syntax_quote
	syntax_quasiquote
	syntax_unquote
	syntax_unquote_splicing
	keyword_prefix
}

// Token preserves its exact source spelling, including quotes and escapes.
// start..end is a half-open UTF-8 byte range. line and column are 1-based;
// columns count bytes, and a tab counts as one column. EOF has an empty range.
pub struct Token {
pub:
	kind   TokenKind
	lexeme string
	start  int
	end    int
	line   int
	column int
}

// TokenSpan is a token returned by Scanner.next, with no owned text or token
// array. Keep the source while using its byte offsets. EOF has an empty range.
pub struct TokenSpan {
pub:
	kind   TokenKind
	start  int
	end    int
	line   int
	column int
}

// text returns the spelling from the source that was scanned. Fixed punctuation,
// booleans and single ASCII bytes share immutable literals; other spellings are
// copied only when requested. No result borrows the scanned source.
pub fn (t TokenSpan) text(source string) string {
	return match t.kind {
		.lparen { '(' }
		.rparen { ')' }
		.vector_start { '#(' }
		.keyword_prefix { '#:' }
		.quote { "'" }
		.quasiquote { '`' }
		.unquote { ',' }
		.unquote_splicing { ',@' }
		.syntax_quote { "#'" }
		.syntax_quasiquote { '#`' }
		.syntax_unquote { '#,' }
		.syntax_unquote_splicing { '#,@' }
		.boolean {
			if t.end - t.start > 2 { return copy_spelling(source, t.start, t.end) }
			match source[t.start + 1] {
				`t` { '#t' }
				`T` { '#T' }
				`f` { '#f' }
				else { '#F' }
			}
		}
		.eof { '' }
		else {
			if t.end - t.start == 1 {
				byte := source[t.start]
				if byte < 128 { return single_byte_spelling(byte) }
			}
			copy_spelling(source, t.start, t.end)
		}
	}
}

// LexError identifies the first invalid token or escape. An unfinished string
// or character points to its opening delimiter. No partial token list escapes.
pub struct LexError {
	Error
pub:
	offset               int
	line                 int
	column               int
	message              string
	incomplete           bool
	read_state_available bool
	read_state           SourceState
}

// msg formats the location and explanation for V's IError interface.
pub fn (e &LexError) msg() string {
	return '${e.line}:${e.column}: ${e.message}'
}

// These ranges came from scanner spans. Preserve exact end offsets, including
// max_i32, which std substr/substr_unsafe otherwise interpret as a sentinel.
@[inline]
fn spelling_view(source string, start int, end int) string {
	return unsafe { (&char(source.str + start)).vstring_literal_with_len(end - start) }
}

@[inline]
fn copy_spelling(source string, start int, end int) string {
	return spelling_view(source, start, end).clone()
}
