module reader

import lexer

// Independent regression oracles; authored without executing builds/tests.
fn test_review_prefix_operand_missing_after_complete_discard_names_outer_prefix() {
	for prefix in ["'", '`', ',', ',@', "#'", '#`', '#,', '#,@'] {
		for discarded in ['#;gone', '#;#;one two', "#;#'#;hidden gone", '#;#1=(dead . #1#)'] {
			source := '\n  ' + prefix + discarded
			if _ := read_all(source) {
				assert false, source
			} else {
				assert err is ReadError, '${source}: ${err.msg()}'
				if err is ReadError {
					assert err.incomplete
					assert err.offset == 3 && err.line == 2 && err.column == 3, '${source}: ${err.msg()}'
					assert err.message == 'abbreviation needs a following datum'
				}
			}
		}
	}
}

fn test_review_prefix_operand_pair_starts_at_actual_operand_after_multiline_discard() {
	for prefix in ["'", '`', ',', ',@', "#'", '#`', '#,', '#,@'] {
		source := prefix + '#;gone\n kept'
		doc := read_all(source) or { panic('${source}: ${err.msg()}') }
		assert doc.forms.len == 1
		root := doc.arena.node(doc.forms[0]) or { panic(err.msg()) }
		name := doc.arena.node(root.car) or { panic(err.msg()) }
		argument := doc.arena.node(root.cdr) or { panic(err.msg()) }
		operand := doc.arena.node(argument.car) or { panic(err.msg()) }
		assert root.start == 0 && root.line == 1 && root.column == 1
		assert name.start == 0 && name.end == prefix.len && name.line == 1 && name.column == 1
		assert argument.start == prefix.len + 8 && argument.line == 2 && argument.column == 2, source
		assert argument.end == source.len
		assert operand.start == argument.start && operand.line == argument.line && operand.column == argument.column
		assert doc.arena.symbol_name(argument.car) or { panic(err.msg()) } == 'kept'
	}
}

fn test_review_prefix_does_not_replace_unfinished_discard_or_compound_diagnostic() {
	for prefix in ["'", '`', ',', ',@', "#'", '#`', '#,', '#,@'] {
		for suffix, opening_delta in {
			'#;':       0
			'#;#;gone': 0
			'#;(lost':  2
		} {
			source := prefix + suffix
			if _ := read_all(source) {
				assert false, source
			} else {
				assert err is ReadError, '${source}: ${err.msg()}'
				if err is ReadError {
					assert err.incomplete
					assert err.offset == prefix.len + opening_delta, '${source}: ${err.msg()}'
					assert err.line == 1 && err.column == err.offset + 1
					assert err.message != 'abbreviation needs a following datum'
				}
			}
		}
	}
}

fn test_review_prefix_does_not_replace_unfinished_string_or_block_diagnostic() {
	for prefix in ["'", '`', ',', ',@', "#'", '#`', '#,', '#,@'] {
		for suffix, opening_delta in {
			'#;"lost': 2
			'#|lost':  0
		} {
			source := prefix + suffix
			if _ := read_all(source) {
				assert false, source
			} else {
				assert err is lexer.LexError, '${source}: ${err.msg()}'
				if err is lexer.LexError {
					assert err.incomplete
					assert err.offset == prefix.len + opening_delta, '${source}: ${err.msg()}'
					assert err.line == 1 && err.column == err.offset + 1
				}
			}
		}
	}
}
