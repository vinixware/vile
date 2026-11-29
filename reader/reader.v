// R5RS section 7.1.2: a datum reader, independent of expression evaluation.
module reader

import lexer

// ReadError points to invalid syntax, or the opening of an unfinished datum.
pub struct ReadError {
	Error
pub:
	offset               int
	line                 int
	column               int
	message              string
	incomplete           bool
	read_state_available bool
	read_state           lexer.SourceState
}

// msg formats a source location for V's IError interface.
pub fn (e &ReadError) msg() string {
	return '${e.line}:${e.column}: ${e.message}'
}

struct Parser {
mut:
	scanner lexer.Scanner
	token   lexer.TokenSpan
	arena   DatumArena
	// Reusable compound-element storage. len is the high-water mark; used
	// identifies the live prefix, so popping a frame never clears/copies IDs.
	pending     []NodeId
	used        int
	line        int = 1
	line_index  u32
	token_flags u8
	label_work  &LabelTable = unsafe { nil }
}

// read_all reads every top-level datum into a flat arena. It consumes scanner
// spans directly, retains source spelling, and returns no partial document on
// error. Nesting is bounded by max_depth; flat lists are read iteratively.
pub fn read_all(source string, options ReadOptions) !Document {
	scanner := lexer.new_scanner(source, fold_case: options.fold_case) or { return with_read_state(err, lexer.SourceState{ fold_case: options.fold_case, consumed: 0 }) }
	mut p := Parser{
		scanner: scanner
		arena:   DatumArena{ source: source }
	}
	p.own_buffers()
	mut published := false
	mut forms := []NodeId{}
	defer {
		p.release_buffers(published)
		if !published { unsafe { forms.free() } }
	}
	p.advance() or { return with_read_state(err, p.scanner.source_state()) }
	p.arena.nodes = new_cell_pool(initial_cell_capacity(source, p.token))
	p.arena.initialize_sentinel()
	for p.token.kind != .eof {
		if p.token.kind == .datum_comment {
			p.skip_comments(0) or { return with_read_state(err, p.scanner.source_state()) }
			continue
		}
		first := p.arena.nodes.len
		value := match p.token.kind {
			.identifier, .number, .boolean, .character, .string_literal {
				p.read_atom() or { return with_read_state(err, p.scanner.source_state()) }
			}
			else { p.read_datum(0) or { return with_read_state(err, p.scanner.source_state()) } }
		}
		if !isnil(p.label_work) && p.label_work.entries.len > 0 {
			p.finish_labels(first) or { return with_read_state(err, p.scanner.source_state()) }
		}
		forms << value
	}
	if !p.scanner.fold_case() { p.arena.flags |= 2 }
	if options.copy_source { p.arena.source = source.clone() }
	published = true
	return Document{ arena: p.arena, forms: forms }
}

fn (mut p Parser) own_buffers() {
	// These buffers never escape as slices or pointers. During construction
	// they have exactly one owner; after return the arena is read-only. Frames
	// retain only IDs/counts, so growth may immediately release the old buffer.
	unsafe {
		p.arena.elements.flags.set(.noslices)
		p.arena.lines.flags.set(.noslices)
		p.pending.flags.set(.noslices)
	}
}

// Pending element IDs and label tables belong to the parser. Only a complete
// document takes ownership of the cell pool, line positions and vector IDs.
fn (mut p Parser) release_buffers(published bool) {
	if !isnil(p.label_work) { p.label_work.release() }
	unsafe {
		p.pending.free()
		if !published {
			free(p.arena.nodes.data)
			p.arena.elements.free()
			p.arena.lines.free()
		}
	}
}

@[inline]
fn (mut p Parser) advance() ! {
	p.token = p.scanner.next()!
	p.token_flags = p.scanner.token_flags()
	if p.token.kind != .eof && p.token.line != p.line { p.record_line()! }
}

@[noinline]
fn (mut p Parser) record_line() ! {
	// Record only token-bearing lines; gaps preserve their original line
	// numbers. Each cell keeps this index, so node positions remain O(1).
	if p.token.kind != .eof && p.token.line != p.line {
		if u64(p.arena.lines.len) >= u64(4294967295) {
			return error('reader source line index exceeds u32 range')
		}
		p.arena.lines << SourceLine{
			start:  p.token.start - p.token.column + 1
			number: p.token.line
		}
		p.line_index = u32(p.arena.lines.len)
		p.line = p.token.line
	}
}

fn (mut p Parser) read_datum(depth int) !NodeId {
	token := p.token
	line_index := p.line_index
	if depth > max_depth {
		return read_error(token, 'datum nesting exceeds ${max_depth}', false)
	}
	match token.kind {
		.lparen {
			p.advance()!
			return p.read_list(token, line_index, depth)
		}
		.vector_start {
			p.advance()!
			return p.read_vector(token, line_index, depth, .vector)
		}
		.quote, .quasiquote, .unquote, .unquote_splicing, .syntax_quote, .syntax_quasiquote,
		.syntax_unquote, .syntax_unquote_splicing {
			p.advance()!
			return p.read_abbreviation(token, line_index, depth)
		}
		.identifier, .number, .boolean, .character, .string_literal {
			return p.read_atom()
		}
		.rparen { return read_error(token, 'unexpected closing parenthesis', false) }
		.dot { return read_error(token, 'dot is only valid after a list element', false) }
		.eof { return read_error(token, 'expected a datum before EOF', true) }
		.bytevector_start {
			p.advance()!
			return p.read_vector(token, line_index, depth, .bytevector)
		}
		.keyword_prefix { return p.read_keyword(token, line_index, depth) }
		.label_definition, .label_reference { return p.read_label(depth) }
		.datum_comment {
			p.skip_comments(depth)!
			return p.read_datum(depth)
		}
	}
}

// Atomic children avoid the recursive dispatch and its saved token snapshot.
// Keep the same depth check before consuming an atom; non-atoms use read_datum.
@[inline]
fn (mut p Parser) read_element(depth int) !NodeId {
	match p.token.kind {
		.identifier, .number, .boolean, .character, .string_literal {
			if depth > max_depth {
				return read_error(p.token, 'datum nesting exceeds ${max_depth}', false)
			}
			return p.read_atom()
		}
		else { return p.read_datum(depth) }
	}
}

// The caller has classified this token as an atom. Top-level atoms need no
// recursive datum dispatch; nested atoms pass read_element's depth guard.
@[inline]
fn (mut p Parser) read_atom() !NodeId {
	kind := match p.token.kind {
		.identifier { Kind.symbol }
		.number { Kind.number }
		.boolean { Kind.boolean }
		.character { Kind.character }
		else { Kind.string_literal }
	}
	if kind == .symbol && p.token_flags & (1 | 2 | 4 | 16) != 0 { p.arena.flags |= 4 }
	id := p.arena.add(Cell{
		kind:       kind
		flags:      p.token_flags
		start:      p.token.start
		end:        p.token.end
		line_index: p.line_index
	})!
	p.advance()!
	return id
}

fn (mut p Parser) read_list(open lexer.TokenSpan, line_index u32, depth int) !NodeId {
	mark := p.used
	for {
		token := p.token
		if token.kind == .datum_comment {
			p.skip_comments(depth + 1)!
			continue
		}
		if token.kind == .eof {
			return read_error(open, 'unterminated list', true)
		}
		if token.kind == .rparen {
			p.advance()!
			if p.used == mark {
				return p.arena.add(Cell{
					kind:       .empty_list
					start:      open.start
					end:        token.end
					line_index: line_index
				})
			}
			return p.build_list(mark, nil_node, open, line_index, token.end, depth == 0 && p.token.kind == .eof)
		}
		if token.kind == .dot {
			if p.used == mark {
				return read_error(token, 'dot needs a preceding list element', false)
			}
			p.advance()!
			after_dot := p.token
			if after_dot.kind == .eof {
				return read_error(open, 'missing dotted tail and closing parenthesis', true)
			}
			if after_dot.kind == .rparen {
				return read_error(after_dot, 'dot needs one following datum', false)
			}
			tail := p.read_element(depth + 1)!
			if p.token.kind == .datum_comment { p.skip_comments(depth + 1)! }
			close := p.token
			if close.kind == .eof {
				return read_error(open, 'unterminated dotted list', true)
			}
			if close.kind != .rparen {
				return read_error(close, 'expected closing parenthesis after dotted tail', false)
			}
			p.advance()!
			return p.build_list(mark, tail, open, line_index, close.end, depth == 0 && p.token.kind == .eof)
		}
		value := p.read_element(depth + 1)!
		p.push_pending(value)
	}
	return no_node
}

@[inline]
fn (mut p Parser) push_pending(id NodeId) {
	if p.used == p.pending.len {
		p.pending << id
	} else {
		p.pending[p.used] = id
	}
	p.used++
}

fn (mut p Parser) build_list(mark int, tail NodeId, open lexer.TokenSpan, line_index u32, end int, final bool) !NodeId {
	base := p.arena.reserve_cells(p.used - mark, final)!
	mut head := tail
	mut slot := base
	// The closing position is now known. Write each immutable pair once,
	// with its final cdr and source span; never revisit a dotted tail datum.
	for i := p.used - 1; i >= mark; i-- {
		value := p.pending[i]
		child := p.arena.stored(value)
		p.arena.put_reserved(slot, Cell{
			kind:       .pair
			car:        value
			cdr:        head
			start:      if i == mark { open.start } else { child.start }
			end:        end
			line_index: if i == mark { line_index } else { child.line_index }
		})
		head = NodeId(slot)
		slot++
	}
	p.used = mark
	return head
}

fn (mut p Parser) read_vector(open lexer.TokenSpan, line_index u32, depth int, kind Kind) !NodeId {
	mark := p.used
	for {
		token := p.token
		if token.kind == .datum_comment {
			p.skip_comments(depth + 1)!
			continue
		}
		if token.kind == .eof {
			return read_error(open, 'unterminated vector', true)
		}
		if token.kind == .dot {
			return read_error(token, 'vectors cannot have dotted tails', false)
		}
		if token.kind == .rparen {
			p.advance()!
			first := p.arena.elements.len
			count := p.used - mark
			p.arena.append_elements(p.pending, mark, count)
			p.used = mark
			return p.arena.add(Cell{
				kind:       kind
				car:        NodeId(first)
				cdr:        NodeId(count)
				start:      open.start
				end:        token.end
				line_index: line_index
			})
		}
		value := p.read_element(depth + 1)!
		child := p.arena.stored(value)
		if kind == .bytevector && child.kind !in [.number, .reference] {
			line, column := p.arena.position(child)
			return ReadError{ offset: child.start, line: line, column: column, message: 'bytevector elements must be number datums' }
		}
		p.push_pending(value)
	}
	return no_node
}

fn (mut p Parser) read_abbreviation(prefix lexer.TokenSpan, line_index u32, depth int) !NodeId {
	if p.token.kind == .datum_comment { p.skip_comments(depth + 1)! }
	peek := p.token
	argument_line_index := p.line_index
	if peek.kind == .eof {
		return read_error(prefix, 'abbreviation needs a following datum', true)
	}
	value := p.read_element(depth + 1)!
	end := p.arena.stored(value).end
	abbreviation := token_abbreviation(prefix.kind)
	// The expansion always needs three cells. Check the ID limit and grow
	// once, then initialize them in the same backward-link order as lists.
	base := p.arena.reserve_cells(3, false)!
	name := NodeId(base)
	argument := NodeId(base + 1)
	p.arena.put_reserved(base, Cell{
		kind:         .symbol
		abbreviation: abbreviation
		start:        prefix.start
		end:          prefix.end
		line_index:   line_index
	})
	p.arena.put_reserved(base + 1, Cell{
		kind:       .pair
		car:        value
		cdr:        nil_node
		start:      peek.start
		end:        end
		line_index: argument_line_index
	})
	p.arena.put_reserved(base + 2, Cell{
		kind:       .pair
		car:        name
		cdr:        argument
		start:      prefix.start
		end:        end
		line_index: line_index
	})
	return NodeId(base + 2)
}

fn read_error(token lexer.TokenSpan, message string, incomplete bool) ReadError {
	return ReadError{
		offset:     token.start
		line:       token.line
		column:     token.column
		message:    message
		incomplete: incomplete
	}
}

fn token_abbreviation(kind lexer.TokenKind) Abbreviation {
	return match kind {
		.quote { Abbreviation.quote }
		.quasiquote { Abbreviation.quasiquote }
		.unquote { Abbreviation.unquote }
		.unquote_splicing { Abbreviation.unquote_splicing }
		.syntax_quote { Abbreviation.syntax_quote }
		.syntax_quasiquote { Abbreviation.syntax_quasiquote }
		.syntax_unquote { Abbreviation.syntax_unquote }
		.syntax_unquote_splicing { Abbreviation.syntax_unquote_splicing }
		else { Abbreviation.none }
	}
}
