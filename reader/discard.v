module reader

struct SkippedDatum {
	kind  Kind
	alias int = -1
}

struct SkippedScope {
mut:
	labels &LabelTable = unsafe { nil }
}

fn (mut scope SkippedScope) label_table() &LabelTable {
	if isnil(scope.labels) { scope.labels = new_label_table() }
	return scope.labels
}

// This scanner advance intentionally emits no AST cells or line-table records
// for ignored data. The next retained token records its source line once.
fn (mut p Parser) advance_skipped() ! {
	p.token = p.scanner.next()!
	p.token_flags = p.scanner.token_flags()
}

@[noinline]
fn (mut p Parser) skip_comments(depth int) ! {
	p.skip_comments_raw(depth)!
	p.record_line()!
}

fn (mut p Parser) skip_comments_raw(depth int) ! {
	for p.token.kind == .datum_comment {
		prefix := p.token
		p.advance_skipped()!
		mut pending := 1
		for pending > 0 {
			if p.token.kind == .datum_comment {
				if pending == max_int {
					return read_error(prefix, 'datum comment count exceeds supported range', false)
				}
				pending++
				p.advance_skipped()!
				continue
			}
			if p.token.kind == .eof {
				return read_error(prefix, 'datum comment needs a datum', true)
			}
			p.skip_isolated_value(depth)!
			pending--
		}
	}
}

fn (mut p Parser) skip_isolated_value(depth int) ! {
	mut scope := SkippedScope{}
	defer { if !isnil(scope.labels) { scope.labels.release() } }
	p.skip_value(depth, mut scope)!
	if !isnil(scope.labels) { scope.labels.resolve()! }
}

fn (mut p Parser) skip_value(depth int, mut scope SkippedScope) !SkippedDatum {
	token := p.token
	if depth > max_depth { return read_error(token, 'datum nesting exceeds ${max_depth}', false) }
	match token.kind {
		.identifier, .number, .boolean, .character, .string_literal {
			kind := match token.kind {
				.identifier { Kind.symbol }
				.number { Kind.number }
				.boolean { Kind.boolean }
				.character { Kind.character }
				else { Kind.string_literal }
			}
			p.advance_skipped()!
			return SkippedDatum{ kind: kind }
		}
		.keyword_prefix {
			p.advance_skipped()!
			p.skip_comments_raw(depth + 1)!
			if p.token.kind != .identifier {
				return read_error(token, 'keyword prefix needs a symbol', p.token.kind == .eof)
			}
			p.advance_skipped()!
			return SkippedDatum{ kind: .keyword }
		}
		.label_definition, .label_reference {
			mut labels := scope.label_table()
			index := labels.index(p.arena.source, token)
			definition := token.kind == .label_definition
			if definition { labels.definition(index, token)! }
			p.advance_skipped()!
			if definition {
				p.skip_comments_raw(depth)!
				if p.token.kind == .eof {
					return read_error(token, 'datum label needs a value', true)
				}
				target := p.skip_value(depth + 1, mut scope)!
				labels.target(index, nil_node, target.alias, target.kind)
			}
			return SkippedDatum{ kind: .reference, alias: index }
		}
		.quote, .quasiquote, .unquote, .unquote_splicing, .syntax_quote, .syntax_quasiquote,
		.syntax_unquote, .syntax_unquote_splicing {
			p.advance_skipped()!
			p.skip_comments_raw(depth + 1)!
			if p.token.kind == .eof {
				return read_error(token, 'abbreviation needs a following datum', true)
			}
			p.skip_value(depth + 1, mut scope)!
			return SkippedDatum{ kind: .pair }
		}
		.lparen, .vector_start, .bytevector_start {
			p.advance_skipped()!
			mut count := 0
			for {
				p.skip_comments_raw(depth + 1)!
				child_token := p.token
				if child_token.kind == .eof {
					return read_error(token, 'unterminated commented compound datum', true)
				}
				if child_token.kind == .rparen {
					p.advance_skipped()!
					return SkippedDatum{
						kind: if token.kind == .bytevector_start {
							.bytevector
						} else if token.kind == .vector_start {
							.vector
						} else if count == 0 {
							.empty_list
						} else {
							.pair
						}
					}
				}
				if child_token.kind == .dot {
					if token.kind != .lparen || count == 0 {
						return read_error(child_token, 'invalid dot in commented datum', false)
					}
					p.advance_skipped()!
					p.skip_comments_raw(depth + 1)!
					p.skip_value(depth + 1, mut scope)!
					p.skip_comments_raw(depth + 1)!
					if p.token.kind != .rparen {
						return read_error(p.token, 'expected closing parenthesis after dotted tail', p.token.kind == .eof)
					}
					p.advance_skipped()!
					return SkippedDatum{ kind: .pair }
				}
				child := p.skip_value(depth + 1, mut scope)!
				if token.kind == .bytevector_start {
					if child.alias >= 0 {
						scope.labels.require_number(child.alias, child_token)
					} else if child.kind != .number {
						return read_error(child_token, 'bytevector elements must be number datums', false)
					}
				}
				count++
			}
		}
		.datum_comment { return read_error(token, 'unexpected comment traversal state', false) }
		.rparen { return read_error(token, 'unexpected closing parenthesis', false) }
		.dot { return read_error(token, 'dot is only valid after a list element', false) }
		.eof { return read_error(token, 'expected a datum before EOF', true) }
	}
}
