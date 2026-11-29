module reader

import lexer

struct AltExpr {
	id              NodeId
	height          int
	can_define      bool
	can_assign_call bool
	header          bool
	value_context   bool
	index_base      NodeId = no_node
	index_key       NodeId = no_node
	index_height    int
}

struct AltParser {
mut:
	scanner lexer.AltScanner
	token   lexer.AltToken
	// Reuse the arena, flat scratch buffer and immutable pair builder, but
	// never enter the ordinary parser's scanner or recursive dispatch.
	base         Parser
	groups       int
	previous_end int
}

enum AltSequence {
	call
	tuple
	array
	vector
}

// read_alt lowers calls, infix expressions and evaluated vector literals to
// the same Document consumed by the Scheme compiler. Source spans are retained.
// (x) groups; (x,) is a one-element list; quoted parentheses always denote lists.
pub fn read_alt(source string, options ReadOptions) !Document {
	mut p := AltParser{
		scanner: lexer.new_alt_scanner(source, fold_case: options.fold_case) or { return with_read_state(err, lexer.SourceState{ fold_case: options.fold_case, consumed: 0 }) }
		base:    Parser{ arena: DatumArena{ source: source } }
	}
	p.base.own_buffers()
	mut published := false
	mut forms := []NodeId{}
	defer {
		p.base.release_buffers(published)
		if !published { unsafe { forms.free() } }
	}
	p.base.arena.nodes = new_cell_pool(64)
	p.base.arena.initialize_sentinel()
	p.advance() or { return with_read_state(err, p.scanner.source_state()) }
	for p.token.span.kind != .eof {
		if p.token.span.kind == .datum_comment {
			p.skip_alt_comments(0, false) or { return with_read_state(err, p.scanner.source_state()) }
			if p.token.span.kind == .unquote {
				p.advance() or { return with_read_state(err, p.scanner.source_state()) }
			}
			continue
		}
		first := p.base.arena.nodes.len
		value := p.expression(0, 0, false) or { return with_read_state(err, p.scanner.source_state()) }
		if !isnil(p.base.label_work) && p.base.label_work.entries.len > 0 {
			p.base.finish_labels(first) or { return with_read_state(err, p.scanner.source_state()) }
		}
		forms << p.statement(value, true)!.id
	}
	if !p.scanner.fold_case() { p.base.arena.flags |= 2 }
	if options.copy_source { p.base.arena.source = source.clone() }
	published = true
	return Document{ arena: p.base.arena, forms: forms }
}

fn (mut p AltParser) advance() ! {
	p.previous_end = p.token.span.end
	p.token = p.scanner.next()!
	p.base.token_flags = p.scanner.token_flags()
	p.record_alt_line()!
}

fn (mut p AltParser) record_alt_line() ! {
	t := p.token.span
	if t.kind != .eof && t.line != p.base.line {
		if u64(p.base.arena.lines.len) >= u64(4294967295) {
			return error('reader source line index exceeds u32 range')
		}
		p.base.arena.lines << SourceLine{ start: t.start - t.column + 1, number: t.line }
		p.base.line_index = u32(p.base.arena.lines.len)
		p.base.line = t.line
	}
}

fn (mut p AltParser) expression(depth int, minimum int, literal bool) !AltExpr {
	if depth > max_depth {
		return read_error(p.token.span, 'datum nesting exceeds ${max_depth}', false)
	}
	if p.token.span.kind == .datum_comment { p.skip_alt_comments(depth, literal)! }
	left := p.primary(depth, literal)!
	result := p.infix(left, depth, minimum, literal)!
	return if left.header { p.finish_header(left, result, depth)! } else { result }
}

fn (mut p AltParser) infix(initial AltExpr, depth int, minimum int, literal bool) !AltExpr {
	mut left := initial
	for p.token.operator || (!literal && p.word('if')) {
		token := p.token.span
		// A completed top-level line ends its form. Inside calls/grouping,
		// infix expressions may continue across arbitrary line breaks.
		if p.line_break() { break }
		computed := !p.token.operator
		operator := if computed { 'if' } else { p.token.text(p.base.arena.source) }
		// A runtime-selected procedure has fixed additive precedence; its
		// binding cannot depend on which branch is selected at execution.
		precedence := if computed { alt_precedence('+') } else { alt_precedence(operator) }
		if precedence < minimum || precedence == 0 { break }
		if computed {
			callee := p.conditional_operator(depth + 1)!
			right := p.expression(depth + 1, precedence + 1, literal)!
			left = p.form([callee, left, right], left.id, right.id)!
			continue
		}
		if operator == ':=' && !left.can_define {
			return read_error(token, 'definition needs a name or named function signature on the left', false)
		}
		if operator == '=' && left.index_base == no_node && !left.can_assign_call
			&& (!left.can_define || p.base.arena.stored(left.id).kind !in [.symbol, .reference]) {
			return read_error(token, 'assignment needs a name or call on the left', false)
		}
		line_index := p.base.line_index
		p.advance()!
		right := p.expression(depth + 1, precedence + 1, literal)!
		if operator in [':=', '='] {
			if operator == '=' && left.index_base != no_node {
				name := p.generated(.alt_vector_set, token, line_index)!
				left = p.application(name, [
					AltExpr{ id: left.index_base, height: left.index_height },
					AltExpr{ id: left.index_key, height: left.index_height },
					right,
				], left.id, right.id)!
				continue
			}
			name := p.generated(if operator == ':=' && p.has_formal_keyword(left.id) {
				.alt_define_star
			} else if operator == ':=' {
				.alt_define
			} else {
				.alt_set
			}, token, line_index)!
			left = p.application(name, [left, right], left.id, right.id)!
			continue
		}
		name := p.operator_name(token, line_index, operator)!
		left = p.application(name, [left, right], left.id, right.id)!
		if operator == '!=' {
			not_name := p.generated(.alt_not, token, line_index)!
			left = p.application(not_name, [left], left.id, left.id)!
		}
	}
	return left
}

fn (mut p AltParser) primary(depth int, literal bool) !AltExpr {
	t := p.token
	span := t.span
	atom_flags := p.base.token_flags
	line_index := p.base.line_index
	mut value := AltExpr{}
	if span.kind == .keyword_prefix {
		value = p.read_alt_keyword(depth)!
	} else if span.kind in [.label_definition, .label_reference] {
		value = p.read_alt_label(depth, literal)!
	} else if span.kind == .bytevector_start {
		p.advance()!
		value = p.literal_bytevector(t, line_index, depth)!
	} else if span.kind in [.quote, .quasiquote, .unquote, .unquote_splicing, .syntax_quote,
		.syntax_quasiquote, .syntax_unquote, .syntax_unquote_splicing] {
		p.advance()!
		if p.token.span.kind == .eof {
			return read_error(span, 'abbreviation needs a following datum', true)
		}
		argument := p.expression(depth + 1, 0, span.kind in [.quote, .quasiquote, .syntax_quote,
			.syntax_quasiquote])!
		abbreviation := token_abbreviation(span.kind)
		name := p.generated(abbreviation, span, line_index)!
		return p.application(name, [argument], name, argument.id)
	} else if span.kind == .lparen || span.kind == .vector_start {
		p.advance()!
		if t.brace {
			value = p.block(t, line_index, depth, literal, false)!
		} else {
			mode := if t.bracket {
				AltSequence.array
			} else if span.kind == .vector_start {
				AltSequence.vector
			} else {
				AltSequence.tuple
			}
			value = p.sequence(t, line_index, depth, literal, mode, AltExpr{})!
		}
	} else if span.kind in [.identifier, .number, .boolean, .character, .string_literal] {
		if literal && t.operator && span.end - span.start == 2 && p.base.arena.source[span.start] == `|` && p.base.arena.source[span.start + 1] == `|` {
			value = AltExpr{ id: p.base.arena.add(Cell{ kind: .symbol, flags: p.base.token_flags | 4, start: span.start, end: span.end, line_index: line_index })!, can_define: true }
			p.base.arena.flags |= 4
			p.advance()!
		} else if t.operator {
			operator := t.text(p.base.arena.source)
			name := p.operator_name(span, line_index, operator)!
			p.advance()!

			// Operator identifiers can be binding targets too: + := *.
			binding_follows := p.token.operator && p.token.text(p.base.arena.source) in [
				':=',
				'=',
			]
			if p.token.span.kind == .lparen && !p.token.bracket && !p.token.brace && !p.line_break() {
				open := p.token
				open_line := p.base.line_index
				p.advance()!
				value = p.sequence(open, open_line, depth, literal, .call, AltExpr{ id: name, can_define: true })!
				if operator == '!=' {
					not_name := p.generated(.alt_not, span, line_index)!
					value = p.application(not_name, [value], not_name, value.id)!
				}
			} else if operator in ['+', '-', '!'] && alt_operand(p.token) && !p.line_break() && !binding_follows {
				argument := p.expression(depth + 1, 8, literal)!
				value = p.application(name, [argument], name, argument.id)!
			} else {
				if operator == '!=' { return read_error(span, '!= requires operands', false) }
				value = AltExpr{ id: name, can_define: true }
			}
		} else {
			kind := match span.kind {
				.identifier { Kind.symbol }
				.number { Kind.number }
				.boolean { Kind.boolean }
				.character { Kind.character }
				else { Kind.string_literal }
			}
			if kind == .symbol && p.base.token_flags & (1 | 2 | 4 | 16) != 0 {
				p.base.arena.flags |= 4
			}
			value = AltExpr{ id: p.base.arena.add(Cell{ kind: kind, flags: p.base.token_flags, start: span.start, end: span.end, line_index: line_index })!, can_define: kind == .symbol }
			p.advance()!
			if !literal && kind == .symbol {
				if p.word_at(span, 'fn', atom_flags) && p.paren() && !p.line_break() {
					value = p.function_or_call(value, span, line_index, depth)!
				} else if (p.word_at(span, 'if', atom_flags) || p.word_at(span, 'while', atom_flags)) && !p.binding_follows() && p.control_operand() && !p.line_break() {
					word := if p.word_at(span, 'if', atom_flags) { 'if' } else { 'while' }
					value = p.control(word, value, span, line_index, depth, false)!
				} else if p.paren() && p.word_at(span, 'for', atom_flags) && !p.line_break() {
					value = p.for_or_call(value, span, line_index, depth)!
				}
			}
		}
	} else {
		return read_error(span, 'expected an alt expression', span.kind == .eof)
	}
	for p.token.span.kind == .lparen && !p.token.brace {
		if p.line_break() { break }
		if p.token.bracket {
			value = p.index(value, depth, literal)!
			continue
		}
		open := p.token
		open_line := p.base.line_index
		p.advance()!
		value = p.sequence(open, open_line, depth, literal, .call, value)!
	}
	return value
}

fn (p &AltParser) line_break() bool {
	if p.groups > 0 { return false }
	for i := p.previous_end; i < p.token.span.start; i++ {
		if string_line_width(p.base.arena.source, i, p.token.span.start) > 0 { return true }
	}
	return false
}

// Blocks are begin forms, not a new scope. Temporarily reset parenthesis
// depth so their statements have the same newline boundaries as top-level
// forms, including when a block is an argument inside another call.
fn (mut p AltParser) block(open lexer.AltToken, line_index u32, depth int, literal bool, value_context bool) !AltExpr {
	outer_groups := p.groups
	p.groups = 0
	defer { p.groups = outer_groups }
	mark := p.base.used
	p.base.push_pending(p.generated(.alt_begin, open.span, line_index)!)
	mut height := 0
	for {
		if p.token.span.kind == .datum_comment {
			p.skip_alt_comments(depth + 1, literal)!
			if p.token.span.kind == .unquote { p.advance()! }
			continue
		}
		token := p.token
		if token.span.kind == .eof { return read_error(open.span, 'unterminated block', true) }
		if token.span.kind == .rparen {
			if !token.brace { return read_error(token.span, 'expected a closing brace', false) }
			p.advance()!
			id := p.base.build_list(mark, nil_node, open.span, line_index, token.span.end, false)!
			return p.checked(AltExpr{ id: id, height: height + 1 }, open.span)
		}
		value := p.expression(depth + 1, 0, literal)!
		if p.token.span.kind == .datum_comment { p.skip_alt_comments(depth + 1, literal)! }
		if p.token.span.kind == .unquote {
			p.advance()!
		} else if p.token.span.kind !in [.rparen, .eof] && !p.line_break() {
			return read_error(p.token.span, 'expected a newline, comma or closing brace', false)
		}
		// A computed operator's final branch value is a procedure reference,
		// just like a call argument. Earlier branch statements still execute.
		result := if literal {
			value
		} else if value_context && p.token.span.kind == .rparen && p.token.brace {
			AltExpr{ ...value, id: p.result_value(value.id, 0)! }
		} else {
			p.statement(value, false)!
		}
		p.base.push_pending(result.id)
		if result.height > height { height = result.height }
	}
	return AltExpr{}
}

@[inline]
fn (mut p AltParser) sequence(open lexer.AltToken, line_index u32, depth int, literal bool, mode AltSequence, callee AltExpr) !AltExpr {
	mut unused := false
	return p.sequence_capture(open, line_index, depth, literal, mode, callee, mut unused)
}

// Only a for header retains individual argument heights. Compile-time
// specialization leaves ordinary calls, tuples and vectors on the same path.
fn (mut p AltParser) sequence_capture[T](open lexer.AltToken, line_index u32, depth int, literal bool, mode AltSequence, callee AltExpr, mut capture T) !AltExpr {
	p.groups++
	defer { p.groups-- }
	mark := p.base.used
	mut argument_literal := literal || mode == .vector
	if mode == .call && p.base.arena.stored(callee.id).kind == .symbol {
		name := p.base.arena.stored(callee.id)
		if source_symbol_matches(p.base.arena.source, name, 'quote') || source_symbol_matches(p.base.arena.source, name, 'quasiquote')
			|| source_symbol_matches(p.base.arena.source, name, 'syntax')
			|| source_symbol_matches(p.base.arena.source, name, 'quasisyntax') {
			argument_literal = true
		}
		if source_symbol_matches(p.base.arena.source, name, 'unquote') || source_symbol_matches(p.base.arena.source, name, 'unquote-splicing')
			|| source_symbol_matches(p.base.arena.source, name, 'unsyntax')
			|| source_symbol_matches(p.base.arena.source, name, 'unsyntax-splicing') {
			argument_literal = false
		}
	}
	mut height := 0
	if mode == .call {
		p.base.push_pending(callee.id)
		height = callee.height
	} else if mode == .array && !literal {
		p.base.push_pending(p.generated(.alt_vector, open.span, line_index)!)
	}
	mut comma := false
	mut tail := nil_node
	mut dotted := false
	mut count := 0
	mut single := AltExpr{}
	for {
		if p.token.span.kind == .datum_comment {
			p.skip_alt_comments(depth + 1, literal)!
			if p.token.span.kind == .unquote { p.advance()! }
			continue
		}
		token := p.token
		if token.span.kind == .eof {
			return read_error(open.span, 'unterminated alt sequence', true)
		}
		if token.span.kind == .rparen {
			if token.bracket != open.bracket || token.brace != open.brace {
				return read_error(token.span, 'mismatched closing delimiter', false)
			}
			p.advance()!
			if mode == .tuple && count == 1 && !comma && !dotted && !literal {
				p.base.used = mark
				return single
			}
			if mode == .vector || (mode == .array && literal) {
				first := p.base.arena.elements.len
				p.base.arena.append_elements(p.base.pending, mark, count)
				p.base.used = mark
				id := p.base.arena.add(Cell{ kind: .vector, car: NodeId(first), cdr: NodeId(count), start: open.span.start, end: token.span.end, line_index: line_index })!
				return p.checked(AltExpr{ id: id, height: height + 1 }, open.span)
			}
			if p.base.used == mark {
				id := p.base.arena.add(Cell{ kind: .empty_list, start: open.span.start, end: token.span.end, line_index: line_index })!
				return AltExpr{ id: id }
			}
			mut start := open.span
			mut start_line := line_index
			if mode == .call {
				cell := p.base.arena.stored(callee.id)
				start = lexer.TokenSpan{ start: cell.start }
				start_line = cell.line_index
			}
			id := p.base.build_list(mark, tail, start, start_line, token.span.end, false)!
			return p.checked(AltExpr{
				id:              id
				height:          height + 1
				can_assign_call: mode == .call && !dotted
				can_define:      mode == .call && callee.can_define && p.base.arena.stored(callee.id).kind in [
					.symbol,
					.reference,
				]
			}, open.span)
		}
		if dotted {
			return read_error(token.span, 'expected a closing delimiter after dotted tail', false)
		}
		if token.span.kind == .dot {
			if mode in [.array, .vector] || p.base.used == mark {
				return read_error(token.span, 'invalid dotted tail', false)
			}
			p.advance()!
			value := p.expression(depth + 1, 0, literal)!
			tail = value.id
			if value.height > height { height = value.height }
			dotted = true
			continue
		}
		value := p.expression(depth + 1, 0, argument_literal)!
		p.base.push_pending(value.id)
		count++
		if count == 1 { single = value }
		$if T is AltForHeader {
			capture.count = count
			match count {
				1 { capture.initial = value }
				2 { capture.condition = value }
				3 { capture.step = value }
				else {}
			}
		}
		if p.token.span.kind == .datum_comment { p.skip_alt_comments(depth + 1, argument_literal)! }
		if value.height > height { height = value.height }
		if p.token.span.kind == .unquote {
			comma = true
			p.advance()!
		} else if p.token.span.kind !in [.rparen, .dot, .eof] {
			return read_error(p.token.span, 'expected a comma or closing delimiter', false)
		}
	}
	return AltExpr{}
}

fn (p &AltParser) checked(value AltExpr, token lexer.TokenSpan) !AltExpr {
	if value.height > max_depth {
		return read_error(token, 'datum nesting exceeds ${max_depth}', false)
	}
	return value
}

fn (mut p AltParser) generated(abbreviation Abbreviation, token lexer.TokenSpan, line_index u32) !NodeId {
	return p.base.arena.add(Cell{ kind: .symbol, abbreviation: abbreviation, start: token.start, end: token.end, line_index: line_index })
}

fn (mut p AltParser) operator_name(token lexer.TokenSpan, line_index u32, name string) !NodeId {
	abbreviation := match name {
		'%' { Abbreviation.alt_remainder }
		'!' { Abbreviation.alt_not }
		'&&' { Abbreviation.alt_and }
		'||' { Abbreviation.alt_or }
		else { Abbreviation.none }
	}
	if abbreviation != .none { return p.generated(abbreviation, token, line_index) }
	return p.base.arena.add(Cell{
		kind:       .symbol
		start:      if name == '!=' {
			token.start + 1
		} else {
			token.start
		}
		end:        if name == '==' { token.end - 1 } else { token.end }
		line_index: line_index
	})
}

// Build a small generated application using the same reusable list buffer as
// parsed calls. Nothing synthetic is appended to or copied into source text.
fn (mut p AltParser) application(name NodeId, arguments []AltExpr, first NodeId, last NodeId) !AltExpr {
	mark := p.base.used
	p.base.push_pending(name)
	mut height := 0
	for argument in arguments {
		p.base.push_pending(argument.id)
		if argument.height > height { height = argument.height }
	}
	start := p.base.arena.stored(first)
	end := p.base.arena.stored(last).end
	id := p.base.build_list(mark, nil_node, lexer.TokenSpan{ start: start.start }, start.line_index, end, false)!
	line, column := p.base.arena.position(start)
	return p.checked(AltExpr{ id: id, height: height + 1 }, lexer.TokenSpan{ start: start.start, line: line, column: column })
}

fn alt_operand(t lexer.AltToken) bool {
	return t.span.kind in [.identifier, .number, .boolean, .character, .string_literal, .lparen,
		.vector_start, .bytevector_start, .keyword_prefix, .label_definition, .label_reference,
		.quote, .quasiquote, .syntax_quote, .syntax_quasiquote, .syntax_unquote,
		.syntax_unquote_splicing]
}

fn alt_precedence(operator string) int {
	return match operator {
		':=', '=' { 1 }
		'||' { 2 }
		'&&' { 3 }
		'==', '!=' { 4 }
		'<', '<=', '>', '>=' { 5 }
		'+', '-' { 6 }
		'*', '/', '%' { 7 }
		else { 0 }
	}
}

// Only a complete statement is eligible. Operands, arguments, initializers,
// assignment values, signatures and quoted data remain ordinary references.
fn (mut p AltParser) statement(value AltExpr, labels_finished bool) !AltExpr {
	kind := p.base.arena.stored(value.id).kind
	if kind !in [.symbol, .reference] { return value }
	// Root label targets have already resolved. A vector/pair alias is a
	// whole expression, while block-local forward references resolve later.
	if kind == .reference && labels_finished && p.base.arena.node(value.id)!.kind != .symbol {
		return value
	}
	cell := p.base.arena.stored(value.id)
	name := p.generated(.alt_statement, lexer.TokenSpan{ start: cell.start, end: cell.end }, cell.line_index)!
	return p.application(name, [value], value.id, value.id)
}
