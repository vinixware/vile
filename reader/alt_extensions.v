module reader

import arena
import lexer

fn (mut p AltParser) read_alt_label(depth int, literal bool) !AltExpr {
	span := p.token.span
	line := p.base.line_index
	mut labels := p.base.labels()
	index := labels.index(p.base.arena.source, span)
	definition := span.kind == .label_definition
	if definition { labels.definition(index, span)! }
	id := p.base.arena.add(Cell{ kind: .reference, car: NodeId(index), start: span.start, end: span.end, line_index: line })!
	labels.add_reference(id)
	p.advance()!
	mut height := 0
	if definition {
		if p.token.span.kind == .eof { return read_error(span, 'datum label needs a value', true) }
		target := p.expression(depth + 1, 0, literal)!
		n := p.base.arena.stored(target.id)
		labels.target(index, target.id, if n.kind == .reference { int(n.car) } else { -1 }, n.kind)
		old := p.base.arena.stored(id)
		p.base.arena.put_reserved(int(id), Cell{ ...old, end: n.end })
		height = target.height
	}
	return AltExpr{ id: id, height: height, can_define: true }
}

fn (mut p AltParser) literal_bytevector(open lexer.AltToken, line_index u32, depth int) !AltExpr {
	p.groups++
	defer { p.groups-- }
	mark := p.base.used
	for {
		if p.token.span.kind == .datum_comment {
			p.skip_alt_comments(depth + 1, true)!
			if p.token.span.kind == .unquote { p.advance()! }
			continue
		}
		span := p.token.span
		if span.kind == .eof { return read_error(open.span, 'unterminated bytevector', true) }
		if span.kind == .rparen {
			if p.token.bracket || p.token.brace {
				return read_error(span, 'mismatched bytevector delimiter', false)
			}
			p.advance()!
			first, count := p.base.arena.elements.len, p.base.used - mark
			p.base.arena.append_elements(p.base.pending, mark, count)
			p.base.used = mark
			return AltExpr{ id: p.base.arena.add(Cell{ kind: .bytevector, car: NodeId(first), cdr: NodeId(count), start: open.span.start, end: span.end, line_index: line_index })! }
		}
		mut value := AltExpr{}
		if span.kind in [.label_definition, .label_reference] {
			value = p.read_alt_label(depth + 1, true)!
		} else if span.kind == .number {
			value = AltExpr{ id: p.base.arena.add(Cell{ kind: .number, start: span.start, end: span.end, line_index: p.base.line_index })! }
			p.advance()!
		} else if p.token.operator && span.end - span.start == 1 && p.base.arena.source[span.start] in [
			`+`,
			`-`,
		] {
			line := p.base.line_index
			p.advance()!
			next := p.token.span
			if next.start != span.end || !lexer.number_spelling(p.base.arena.source, span.start, next.end) {
				return read_error(span, 'bytevector elements must be number datums', false)
			}
			value = AltExpr{ id: p.base.arena.add(Cell{ kind: .number, start: span.start, end: next.end, line_index: line })! }
			p.advance()!
		} else {
			return read_error(span, 'bytevector elements must be number datums', false)
		}
		p.base.push_pending(value.id)
		if p.token.span.kind !in [.rparen, .unquote, .datum_comment] && p.token.span.start == p.previous_end {
			return read_error(p.token.span, 'bytevector elements need a separator', false)
		}
		if p.token.span.kind == .datum_comment { p.skip_alt_comments(depth + 1, true)! }
		if p.token.span.kind == .unquote { p.advance()! }
	}
	return AltExpr{}
}

struct DiscardFailure {
mut:
	error IError = none
}

// A temporary lowered Alt expression is needed for its contextual grammar, but
// neither its cells nor decoder metadata escape the standard scratch arena.
fn (mut p AltParser) discard_alt_expression(depth int, literal bool) ! {
	mut storage := arena.new(chunk_size: 4096)
	defer { storage.free() }
	failed := p.discard_alt_in(storage, depth, literal)
	// Copy diagnostics while the scratch data is still alive. The helper has
	// already restored the caller's parser and allocation owner.
	if failed.error !is none {
		cause := copy_reader_error(failed.error)
		storage.free()
		return cause
	}
	storage.free()
	p.base.token_flags = p.scanner.token_flags()
	p.record_alt_line()!
}

fn (mut p AltParser) discard_alt_in(storage arena.Arena, depth int, literal bool) DiscardFailure {
	storage.push()
	defer { storage.pop() }
	old := p.base
	defer { p.base = old }
	p.base = Parser{ arena: DatumArena{ source: old.arena.source }, token_flags: p.scanner.token_flags() }
	defer { if !isnil(p.base.label_work) { p.base.label_work.release() } }
	p.base.own_buffers()
	p.base.arena.nodes = new_scratch_cell_pool(64)
	p.base.arena.initialize_sentinel()
	mut failed := DiscardFailure{}
	p.record_alt_line() or { failed.error = err }
	if failed.error is none {
		p.expression(depth, 0, literal) or {
			failed.error = err
			AltExpr{}
		}
	}
	if failed.error is none { p.base.finish_labels(1) or { failed.error = err } }
	return failed
}

fn copy_reader_error(cause IError) IError {
	if cause is ReadError { return ReadError{ ...cause, message: cause.message.clone() } }
	if cause is lexer.LexError { return lexer.LexError{ ...cause, message: cause.message.clone() } }
	return error_with_code(cause.msg().clone(), cause.code())
}

fn (mut p AltParser) skip_alt_comments(depth int, literal bool) ! {
	previous_end := p.previous_end
	for p.token.span.kind == .datum_comment {
		prefix := p.token.span
		p.advance()!
		mut pending := 1
		for pending > 0 {
			if p.token.span.kind == .datum_comment {
				pending++
				p.advance()!
				continue
			}
			if p.token.span.kind == .eof {
				return read_error(prefix, 'datum comment needs an expression', true)
			}
			p.discard_alt_expression(depth, literal)!
			pending--
		}
	}
	p.previous_end = previous_end
}
