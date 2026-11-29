module reader

import lexer

// Bound both sampling work and speculative allocation. This is only a sizing
// hint: malformed/truncated samples are discarded and the real scanner is never
// advanced. Syntax and lexical error precedence remain the parser's decision.
fn initial_cell_capacity(source string, first lexer.TokenSpan) int {
	if first.kind == .eof { return 1 }
	if first.kind == .datum_comment { return 64 }
	if first.end == source.len && int(first.kind) >= int(lexer.TokenKind.identifier)
		&& int(first.kind) <= int(lexer.TokenKind.string_literal) {
		return 2
	}
	if source.len < 4096 { return 64 }
	limit := if source.len < 1024 { source.len } else { 1024 }
	// Borrow a bounded prefix synchronously. Mark it non-owning so even an
	// autofree build cannot free the retained source through this temporary.
	prefix := unsafe { (&char(source.str)).vstring_literal_with_len(limit) }
	mut probe := lexer.new_scanner(prefix) or { return 64 }
	mut atoms := 0
	mut keywords := 0
	mut compounds := 0
	mut abbreviations := 0
	mut covered := 0
	for _ in 0 .. 32 {
		token := probe.next() or { return 64 }
		covered = token.end
		match token.kind {
			.datum_comment { return 64 }
			.keyword_prefix { keywords++ }
			.identifier, .number, .boolean, .character, .string_literal { atoms++ }
			.lparen, .vector_start { compounds++ }
			.quote, .quasiquote, .unquote, .unquote_splicing, .syntax_quote, .syntax_quasiquote,
			.syntax_unquote, .syntax_unquote_splicing {
				abbreviations++
			}
			.eof { break }
			else {}
		}
	}
	if covered == 0 { return 64 }
	// A bounded sample ending inside one huge keyword name must not scale a
	// three-cell scalar's reservation with the complete source length.
	if keywords == 1 && atoms == 1 && compounds == 0 && abbreviations == 0
		&& covered == limit && source.len > limit {
		return 64
	}
	// Atoms under lists need both atom and pair cells. Root-only atom streams
	// need one cell each. Quotes expand to three additional cells; each keyword
	// retains one name-metadata cell in addition to its atomic cell.
	weight := atoms * (if compounds == 0 && abbreviations == 0 { 1 } else { 2 }) +
		compounds + abbreviations * 3 + keywords
	estimate := f64(source.len) * f64(weight) / f64(covered)
	if estimate >= 131008 { return 131072 }
	return int(estimate) + 64
}
