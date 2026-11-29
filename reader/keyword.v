module reader

import lexer

// A keyword retains a source-backed symbol cell as name metadata. It is an
// atomic datum: the name never participates in syntax binding or graph edges.
fn (mut p Parser) read_keyword(prefix lexer.TokenSpan, line_index u32, depth int) !NodeId {
	p.advance()!
	if p.token.kind == .datum_comment { p.skip_comments(depth + 1)! }
	if p.token.kind != .identifier {
		return read_error(prefix, 'keyword prefix needs a symbol', p.token.kind == .eof)
	}
	name := p.read_atom()!
	return p.arena.add(Cell{ kind: .keyword, car: name, start: prefix.start, end: p.arena.stored(name).end, line_index: line_index })
}

// keyword_name decodes with the same Unicode, escape, and case-folding rules
// as symbol_name. The returned string owns its bytes.
pub fn (a &DatumArena) keyword_name(id NodeId) !string {
	n := a.semantic_cell(id)!
	if n.kind != .keyword { return error('reader node ${id} is not a keyword') }
	return a.symbol_text(a.stored(n.car))
}
