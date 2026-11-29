module reader

fn (mut p AltParser) read_alt_keyword(depth int) !AltExpr {
	prefix := p.token.span
	line := p.base.line_index
	p.advance()!
	if p.token.span.kind == .datum_comment { p.skip_alt_comments(depth + 1, true)! }
	span := p.token.span
	if span.kind != .identifier {
		return read_error(prefix, 'keyword prefix needs a symbol', span.kind == .eof)
	}
	// || denotes an empty barred symbol in datum context, including here.
	flags := p.base.token_flags | if p.token.operator && span.end - span.start == 2 && p.base.arena.source[span.start] == `|` && p.base.arena.source[span.start + 1] == `|` {
		u8(4)
	} else {
		u8(0)
	}
	if flags & (1 | 2 | 4 | 16) != 0 { p.base.arena.flags |= 4 }
	name := p.base.arena.add(Cell{ kind: .symbol, flags: flags, start: span.start, end: span.end, line_index: p.base.line_index })!
	p.advance()!
	return AltExpr{ id: p.base.arena.add(Cell{ kind: .keyword, car: name, start: prefix.start, end: span.end, line_index: line })! }
}
