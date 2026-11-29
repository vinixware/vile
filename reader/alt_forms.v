module reader

import lexer

struct AltForHeader {
mut:
	initial   AltExpr
	condition AltExpr
	step      AltExpr
	count     int
}

fn (mut p AltParser) for_or_call(callee AltExpr, origin lexer.TokenSpan, line_index u32, depth int) !AltExpr {
	if depth > max_depth { return read_error(origin, 'datum nesting exceeds ${max_depth}', false) }
	open := p.token
	open_line := p.base.line_index
	p.advance()!
	mut header := AltForHeader{}
	call := p.sequence_capture(open, open_line, depth, false, .call, callee, mut header)!
	if !p.block_follows() { return call }
	if header.count != 3 || p.base.arena.stored(call.id).kind != .pair {
		return read_error(origin, 'for needs an initializer, condition and step before its block', false)
	}
	// A dotted signature remains an ordinary call, but cannot be a for header.
	mut rest := p.base.arena.stored(call.id).cdr
	for _ in 0 .. 3 { rest = p.base.arena.stored(rest).cdr }
	if p.base.arena.stored(rest).kind != .empty_list {
		return read_error(origin, 'for header must be a proper argument list', false)
	}
	body := p.scoped_body(p.body(depth + 1)!)!
	begin := p.generated(.alt_begin, origin, line_index)!
	effect := p.form([AltExpr{ id: nil_node }, header.step], callee.id, header.step.id)!
	bindings := p.form([effect], callee.id, header.step.id)!
	mut loop := p.while_form(header.condition, body, origin, line_index)!
	// The loop and its argument spine are still private. Install printable
	// effect-only steps without a dummy variable or reader-only metadata.
	cell := p.base.arena.stored(loop.id)
	argument_cell := p.base.arena.stored(cell.cdr)
	p.base.arena.put_reserved(int(cell.cdr), Cell{ ...argument_cell, car: bindings.id })
	if bindings.height + 1 > loop.height {
		loop = p.checked(AltExpr{ ...loop, height: bindings.height + 1 }, origin)!
	}
	block := p.application(begin, [header.initial, loop], callee.id, loop.id)!
	return p.scoped_body(block)
}

fn (p &AltParser) paren() bool {
	return p.token.span.kind == .lparen && !p.token.bracket && !p.token.brace
}

fn (p &AltParser) binding_follows() bool {
	if !p.token.operator { return false }
	span := p.token.span
	source := p.base.arena.source
	return (span.end - span.start == 1 && source[span.start] == `=`)
		|| (span.end - span.start == 2 && source[span.start] == `:` && source[span.start + 1] == `=`)
}

fn (p &AltParser) control_operand() bool {
	if !alt_operand(p.token) || p.token.bracket { return false }
	// Binary infix operators following a keyword name use it as a value.
	// ! is unambiguously a unary condition; unary +/- can be parenthesized.
	return !p.token.operator || (p.token.span.end - p.token.span.start == 1
		&& p.base.arena.source[p.token.span.start] == `!`)
}

fn (p &AltParser) word(expected string) bool {
	if p.token.span.kind != .identifier || p.token.operator { return false }
	return p.word_at(p.token.span, expected, p.base.token_flags)
}

fn (p &AltParser) word_at(span lexer.TokenSpan, expected string, flags u8) bool {
	return source_symbol_matches(p.base.arena.source, Cell{ kind: .symbol, flags: flags, start: span.start, end: span.end }, expected)
}

fn (mut p AltParser) body(depth int) !AltExpr {
	return p.value_body(depth, false)
}

fn (mut p AltParser) value_body(depth int, value_context bool) !AltExpr {
	open := p.token
	if depth > max_depth {
		return read_error(open.span, 'datum nesting exceeds ${max_depth}', false)
	}
	if open.span.kind != .lparen || !open.brace {
		return read_error(open.span, 'expected a block body', open.span.kind == .eof)
	}
	line_index := p.base.line_index
	p.advance()!
	return p.block(open, line_index, depth, false, value_context)
}

fn (mut p AltParser) function_or_call(callee AltExpr, origin lexer.TokenSpan, line_index u32, depth int) !AltExpr {
	if depth > max_depth { return read_error(origin, 'datum nesting exceeds ${max_depth}', false) }
	open := p.token
	open_line := p.base.line_index
	p.advance()!
	call := p.sequence(open, open_line, depth, false, .call, callee)!
	if !p.block_follows() { return call }
	cell := p.base.arena.stored(call.id)
	parameters := if cell.cdr == nil_node {
		AltExpr{ id: p.base.arena.add(Cell{ kind: .empty_list, start: open.span.start, end: cell.end, line_index: open_line })! }
	} else {
		param_cell := p.base.arena.stored(cell.cdr)
		p.base.arena.put_reserved(int(cell.cdr), Cell{ ...param_cell, start: open.span.start, line_index: open_line })
		AltExpr{ id: cell.cdr, height: call.height }
	}
	body := p.body(depth + 1)!
	name := p.generated(if p.has_formal_keyword(parameters.id) {
		.alt_lambda_star
	} else {
		.alt_lambda
	}, origin, line_index)!
	parts := p.form([parameters, body], parameters.id, body.id)!
	// The call's prefix cell is still private. Reuse it as the lambda prefix
	// rather than abandoning an extra cell for every function literal.
	p.base.arena.put_reserved(int(call.id), Cell{ ...cell, car: name, cdr: parts.id, end: p.base.arena.stored(body.id).end })
	return p.checked(AltExpr{ id: call.id, height: parts.height }, origin)
}

// Inspect only function literals or named definitions. Ordinary calls and
// expressions keep their existing single-pass reader path.
fn (p &AltParser) has_formal_keyword(id NodeId) bool {
	mut cursor := id
	for _ in 0 .. p.base.arena.len() {
		cell := p.base.arena.stored(cursor)
		if cell.kind != .pair { return false }
		if p.base.arena.stored(cell.car).kind == .keyword { return true }
		cursor = cell.cdr
	}
	return false
}

fn (p &AltParser) block_follows() bool {
	return p.token.span.kind == .lparen && p.token.brace
}

fn (mut p AltParser) conditional_operator(depth int) !AltExpr {
	origin := p.token.span
	line_index := p.base.line_index
	name := p.base.arena.add(Cell{ kind: .symbol, start: origin.start, end: origin.end, line_index: line_index })!
	p.advance()!
	// Parse only the selector, so a parenthesized/indexed right operand
	// remains the binary argument instead of becoming a postfix call.
	value := p.control('if', AltExpr{ id: name, can_define: true }, origin, line_index, depth, true)!
	if !value.header { return value }
	return p.finish_header(value, p.infix(value, depth, 0, false)!, depth)
}

fn (mut p AltParser) control(word string, name AltExpr, origin lexer.TokenSpan, line_index u32, depth int, value_context bool) !AltExpr {
	if depth > max_depth { return read_error(origin, 'datum nesting exceeds ${max_depth}', false) }
	mut condition := AltExpr{}
	if p.paren() {
		open := p.token
		open_line := p.base.line_index
		p.advance()!
		legacy := p.sequence(open, open_line, depth, false, .call, name)!
		call_tail := p.base.arena.stored(legacy.id).cdr
		first := p.base.arena.stored(call_tail)
		if first.kind != .pair || first.cdr != nil_node || p.binding_follows() {
			if p.token.brace && p.token.span.kind == .lparen {
				return read_error(origin, '${word} needs one condition before its block', false)
			}
			return legacy
		}
		condition = AltExpr{ id: first.car, height: legacy.height - 1, can_define: p.base.arena.stored(first.car).kind == .symbol }
		if !p.block_follows() {
			if !p.line_break() && (p.token.operator || p.word('if')) {
				// Carry the possible header through ordinary precedence parsing.
				// Its temporary height treats the call as a transparent wrapper;
				// finish_header either removes it or restores its actual height.
				return AltExpr{ ...legacy, height: condition.height, header: true, value_context: value_context }
			}
			return legacy
		}
	} else {
		condition = p.expression(depth + 1, 0, false)!
	}
	return p.control_body(word, name, condition, origin, line_index, depth, value_context)
}

fn (mut p AltParser) control_body(word string, name AltExpr, condition AltExpr, origin lexer.TokenSpan, line_index u32, depth int, value_context bool) !AltExpr {
	body := p.scoped_body(p.value_body(depth + 1, value_context)!)!
	if word == 'while' { return p.while_form(condition, body, origin, line_index) }
	if p.word('else') {
		p.advance()!
		mut alternative := AltExpr{}
		if p.word('if') {
			nested := p.token.span
			nested_line := p.base.line_index
			id := p.base.arena.add(Cell{ kind: .symbol, start: nested.start, end: nested.end, line_index: nested_line })!
			p.advance()!
			alternative = p.control('if', AltExpr{ id: id, can_define: true }, nested, nested_line, depth + 1, value_context)!
			if alternative.header {
				alternative = p.finish_header(alternative, p.infix(alternative, depth + 1, 0, false)!, depth + 1)!
			}
		} else {
			alternative = p.scoped_body(p.value_body(depth + 1, value_context)!)!
		}
		return p.application(name.id, [condition, body, alternative], name.id, alternative.id)
	}
	return p.application(name.id, [condition, body], name.id, body.id)
}

fn (mut p AltParser) finish_header(initial AltExpr, result AltExpr, depth int) !AltExpr {
	call := p.base.arena.stored(initial.id)
	argument := p.base.arena.stored(call.cdr).car
	argument_cell := p.base.arena.stored(argument)
	name := p.base.arena.stored(call.car)
	line, column := p.base.arena.position(name)
	origin := lexer.TokenSpan{ kind: .identifier, start: name.start, end: name.end, line: line, column: column }
	header := p.block_follows()
	mut current := result.id
	mut levels := 0
	mut path := []NodeId{}
	for current != initial.id {
		cell := p.base.arena.stored(current)
		assert cell.kind == .pair
		if header { path << current }
		child := p.base.arena.stored(cell.car)
		if cell.car == initial.id || (child.kind == .pair && child.start <= call.start) {
			current = cell.car
			levels++
		} else {
			current = cell.cdr
		}
	}
	if !header {
		height := result.height + int(result.height == initial.height + levels)
		return p.checked(AltExpr{ ...result, height: height, header: false }, origin)
	}
	if path.len > 0 {
		// Only freshly built infix spine cells are revisited, before the
		// expression is published. No source node or shared argument is changed.
		last := path.last()
		link := p.base.arena.stored(last)
		p.base.arena.put_reserved(int(last), if link.car == initial.id {
			Cell{ ...link, car: argument }
		} else {
			Cell{ ...link, cdr: argument }
		})
		for id in path {
			cell := p.base.arena.stored(id)
			if cell.start == call.start {
				p.base.arena.put_reserved(int(id), Cell{ ...cell, start: argument_cell.start, line_index: argument_cell.line_index })
			}
		}
	}
	condition := AltExpr{ id: if path.len == 0 { argument } else { result.id }, height: result.height }
	word := if p.word_at(origin, 'if', name.flags) { 'if' } else { 'while' }
	return p.control_body(word, AltExpr{ id: call.car }, condition, origin, name.line_index, depth, initial.value_context)
}

fn (mut p AltParser) scoped_body(body AltExpr) !AltExpr {
	cell := p.base.arena.stored(body.id)
	name := p.generated(.alt_let, lexer.TokenSpan{ start: cell.start, end: cell.start + 1 }, cell.line_index)!
	return p.application(name, [AltExpr{ id: nil_node }, body], body.id, body.id)
}

fn (mut p AltParser) while_form(condition AltExpr, body AltExpr, origin lexer.TokenSpan, line_index u32) !AltExpr {
	// do supplies its own hygienic loop binding. Empty or/and produce #f/#t
	// without synthetic source text or depending on a rebindable not function.
	false_name := p.generated(.alt_or, origin, line_index)!
	false_value := p.application(false_name, [], false_name, false_name)!
	true_name := p.generated(.alt_and, origin, line_index)!
	true_value := p.application(true_name, [], true_name, true_name)!
	if_name := p.generated(.alt_if, origin, line_index)!
	inverse := p.application(if_name, [condition, false_value, true_value], if_name, condition.id)!
	termination := p.form([inverse], inverse.id, inverse.id)!
	do_name := p.generated(.alt_do, origin, line_index)!
	return p.application(do_name, [AltExpr{ id: nil_node }, termination, body], do_name, body.id)
}

fn (mut p AltParser) index(base AltExpr, depth int, literal bool) !AltExpr {
	open := p.token.span
	line_index := p.base.line_index
	p.advance()!
	p.groups++
	defer { p.groups-- }
	if p.token.span.kind == .rparen {
		return read_error(p.token.span, 'index needs an expression', false)
	}
	key := p.expression(depth + 1, 0, literal)!
	close := p.token
	if close.span.kind != .rparen || !close.bracket {
		return read_error(close.span, 'expected a closing bracket after the index', close.span.kind == .eof)
	}
	p.advance()!
	name := p.generated(.alt_vector_ref, open, line_index)!
	mark := p.base.used
	p.base.push_pending(name)
	p.base.push_pending(base.id)
	p.base.push_pending(key.id)
	start := p.base.arena.stored(base.id)
	id := p.base.build_list(mark, nil_node, lexer.TokenSpan{ start: start.start }, start.line_index, close.span.end, false)!
	height := if base.height > key.height { base.height } else { key.height }
	return p.checked(AltExpr{ id: id, height: height + 1, index_base: base.id, index_key: key.id, index_height: height }, open)
}

// A syntax list with no implicit operator. Include every child's height, also
// when the first element is a computed procedure rather than a symbol.
fn (mut p AltParser) form(elements []AltExpr, first NodeId, last NodeId) !AltExpr {
	mark := p.base.used
	mut height := 0
	for element in elements {
		p.base.push_pending(element.id)
		if element.height > height { height = element.height }
	}
	start := p.base.arena.stored(first)
	end := p.base.arena.stored(last).end
	id := p.base.build_list(mark, nil_node, lexer.TokenSpan{ start: start.start }, start.line_index, end, false)!
	line, column := p.base.arena.position(start)
	return p.checked(AltExpr{ id: id, height: height + 1 }, lexer.TokenSpan{ start: start.start, line: line, column: column })
}

// A computed operator consumes the final value of its branch. Strip statement
// calls only along result paths, leaving earlier effects and function bodies
// intact. All edited cells are still private parser output; no copied tree.
fn (mut p AltParser) result_value(id NodeId, depth int) !NodeId {
	if depth > max_depth { return error('computed operator result nesting exceeds limit') }
	root := p.base.arena.stored(id)
	if root.kind != .pair { return id }
	head := p.base.arena.stored(root.car)
	if head.kind != .symbol { return id }
	if head.abbreviation == .alt_statement {
		return p.base.arena.stored(root.cdr).car
	}
	conditional := head.abbreviation == .alt_if || source_symbol_matches(p.base.arena.source, head, 'if')
	sequence := head.abbreviation in [.alt_begin, .alt_let] || source_symbol_matches(p.base.arena.source, head, 'begin')
	if conditional {
		condition := p.base.arena.stored(root.cdr)
		if condition.kind != .pair { return id }
		mut branch := condition.cdr
		for _ in 0 .. 2 {
			cell := p.base.arena.stored(branch)
			if cell.kind != .pair { break }
			value := p.result_value(cell.car, depth + 1)!
			p.base.arena.put_reserved(int(branch), Cell{ ...cell, car: value })
			branch = cell.cdr
		}
	} else if sequence {
		mut cursor := root.cdr
		for {
			cell := p.base.arena.stored(cursor)
			if cell.kind != .pair { break }
			if p.base.arena.stored(cell.cdr).kind != .pair {
				value := p.result_value(cell.car, depth + 1)!
				p.base.arena.put_reserved(int(cursor), Cell{ ...cell, car: value })
				break
			}
			cursor = cell.cdr
		}
	}
	return id
}
