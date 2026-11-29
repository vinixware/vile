module reader

import lexer

fn parse_one(source string) Document {
	doc := read_all(source) or { panic('${source}: ${err}') }
	assert doc.forms.len == 1, source
	return doc
}

fn print_one(source string) string {
	doc := parse_one(source)
	return doc.arena.write(doc.forms[0]) or { panic(err) }
}

fn syntax_failure(source string) ReadError {
	if doc := read_all(source) {
		assert false, 'expected a read error for ${source}, got ${doc.forms.len} forms'
	} else {
		assert err is ReadError, 'expected ReadError, got ${err}'
		if err is ReadError { return err }
	}
	return ReadError{}
}

fn test_empty_document_and_empty_list_are_distinct() {
	empty := read_all('; comment\n') or { panic(err) }
	assert empty.forms.len == 0
	assert empty.arena.len() == 1
	assert empty.arena.node(nil_node) or { panic(err) } == Node{ kind: .empty_list }
	doc := parse_one('()')
	assert doc.forms[0] != nil_node
	n := doc.arena.node(doc.forms[0]) or { panic(err) }
	assert n.kind == .empty_list
	assert n.start == 0 && n.end == 2
	assert doc.arena.write(doc.forms[0]) or { panic(err) } == '()'
}

fn test_atom_categories() {
	for source, expected in {
		'hello':   Kind.symbol
		'42':      Kind.number
		'-3/4':    Kind.number
		'#E#XAB':  Kind.number
		'1+2i':    Kind.number
		'#t':      Kind.boolean
		'#F':      Kind.boolean
		r'#\λ':    Kind.character
		'"hello"': Kind.string_literal
	} {
		doc := parse_one(source)
		n := doc.arena.node(doc.forms[0]) or { panic(err) }
		assert n.kind == expected, source
		assert doc.arena.raw_text(doc.forms[0]) or { panic(err) } == source
	}
}

fn test_keywords_are_symbols_and_lists_are_data() {
	assert print_one('(IF DEFINE + lambda)') == '(if define + lambda)'
	assert print_one('(1 2 3)') == '(1 2 3)'
	assert print_one('(if)') == '(if)'
	assert print_one('(lambda . x)') == '(lambda . x)'
}

fn test_pair_chain_uses_node_ids() {
	doc := parse_one('(a b c)')
	assert doc.arena.len() == 7 // sentinel, three symbols, three pairs
	mut current := doc.forms[0]
	for expected in ['a', 'b', 'c'] {
		n := doc.arena.node(current) or { panic(err) }
		assert n.kind == .pair
		assert doc.arena.symbol_name(n.car) or { panic(err) } == expected
		current = n.cdr
	}
	assert current == nil_node
}

fn test_nested_lists() {
	for source in ['(a (b c) d)', '((a) (b) ())', '(() ())', '((()))', '(+ 2 (* 3 4))'] {
		assert print_one(source) == source
	}
}

fn test_dotted_pairs_and_list_tails() {
	for source, expected in {
		'(a . b)':             '(a . b)'
		'(a b . c)':           '(a b . c)'
		'(a . ())':            '(a)'
		'(a . (b c))':         '(a b c)'
		'((a . b) . (c . d))': '((a . b) c . d)'
		'(a . #())':           '(a . #())'
		'(a . "x")':           '(a . "x")'
	} {
		assert print_one(source) == expected, source
	}
}

fn test_dot_is_a_token_and_ellipsis_is_a_symbol() {
	assert print_one('(... . ...)') == '(... . ...)'
	assert print_one('(a.b .5)') == '(a.b .5)'
}

fn test_invalid_dotted_syntax() {
	for source in ['.', '(.)', '(. a)', '(a .)', '(a . .)', '(a . b c)', '(a . b . c)', '(a . b .)',
		'(a . b))'] {
		assert !syntax_failure(source).incomplete, source
	}
}

fn test_unfinished_lists_and_dotted_tails() {
	for source in ['(', '(a', '(a .', '(a . b', '(a (b)', '(a . (b)'] {
		assert syntax_failure(source).incomplete, source
	}
}

fn test_unexpected_closing_parenthesis() {
	err := syntax_failure('a\n )')
	assert err.offset == 3
	assert err.line == 2
	assert err.column == 2
	assert !err.incomplete
	assert err.msg().starts_with('2:2: ')
}

fn test_unfinished_list_points_to_opening() {
	err := syntax_failure('; hi\r\n  (a\n b')
	assert err.offset == 8
	assert err.line == 2
	assert err.column == 3
}

fn test_dotted_tail_error_points_to_extra_datum() {
	err := syntax_failure('(a . b\n c)')
	assert err.offset == 8
	assert err.line == 2
	assert err.column == 2
}

fn test_abbreviations_expand_to_pairs() {
	for source, expected in {
		"'a":          '(quote a)'
		"'()":         '(quote ())'
		"''a":         '(quote (quote a))'
		'`a':          '(quasiquote a)'
		',a':          '(unquote a)'
		',@a':         '(unquote-splicing a)'
		'`(a ,b ,@c)': '(quasiquote (a (unquote b) (unquote-splicing c)))'
		"'(a . b)":    '(quote (a . b))'
	} {
		assert print_one(source) == expected, source
	}
}

fn test_synthetic_quote_symbol_has_a_name_without_owned_text() {
	doc := parse_one("'A")
	root := doc.arena.node(doc.forms[0]) or { panic(err) }
	name := doc.arena.node(root.car) or { panic(err) }
	assert name.kind == .symbol
	assert name.abbreviation == .quote
	assert doc.arena.symbol_name(root.car) or { panic(err) } == 'quote'
	argument := doc.arena.node(root.cdr) or { panic(err) }
	assert argument.kind == .pair
	assert argument.cdr == nil_node
	assert doc.arena.symbol_name(argument.car) or { panic(err) } == 'a'
}

fn test_incomplete_and_invalid_abbreviations() {
	for source in ["'", '`', ',', ',@', "' ; comment\n"] {
		assert syntax_failure(source).incomplete
	}
	for source in ["')", "'.", ',@)'] {
		assert !syntax_failure(source).incomplete
	}
}

fn test_missing_abbreviation_value_points_to_prefix() {
	err := syntax_failure('\n  ,@ ; comment')
	assert err.offset == 3
	assert err.line == 2
	assert err.column == 3
}

fn test_vectors() {
	for source in ['#()', '#(1 2 3)', '#(a (b . c) #t "d")', '#(#() #())'] {
		assert print_one(source) == source
	}
}

fn test_nested_vectors_preserve_contiguous_element_ranges() {
	source := '#(a #(b c) d #() #(e #(f) g) h)'
	doc := parse_one(source)
	root := doc.forms[0]
	n := doc.arena.node(root) or { panic(err) }
	assert n.kind == .vector && n.count == 6
	assert doc.arena.symbol_name(doc.arena.vector_at(root, 0) or { panic(err) }) or { panic(err) } == 'a'
	inner := doc.arena.vector_at(root, 1) or { panic(err) }
	assert doc.arena.node(inner) or { panic(err) }.count == 2
	assert doc.arena.write(inner) or { panic(err) } == '#(b c)'
	assert doc.arena.write(doc.arena.vector_at(root, 4) or { panic(err) }) or { panic(err) } == '#(e #(f) g)'
	assert doc.arena.write(root) or { panic(err) } == source
	assert doc.arena.elements.len == 12
}

fn test_vector_scratch_is_reused_across_top_level_forms() {
	doc := read_all('#(a b) #(#(c) d) #(e f)') or { panic(err) }
	assert doc.forms.len == 3
	assert doc.arena.write(doc.forms[0]) or { panic(err) } == '#(a b)'
	assert doc.arena.write(doc.forms[1]) or { panic(err) } == '#(#(c) d)'
	assert doc.arena.write(doc.forms[2]) or { panic(err) } == '#(e f)'
}

fn test_vector_errors() {
	for source in ['#(. a)', '#(a . b)', '#(a .)', '#(a . b c)'] {
		assert !syntax_failure(source).incomplete
	}
	for source in ['#(', '#(a', '#(#()'] {
		assert syntax_failure(source).incomplete
	}
}

fn test_source_ranges_of_lists_and_dotted_list_tail() {
	doc := parse_one('\n  (a . (b c))')
	head := doc.arena.node(doc.forms[0]) or { panic(err) }
	assert head.start == 3 && head.end == 14
	assert head.line == 2 && head.column == 3
	tail := doc.arena.node(head.cdr) or { panic(err) }
	assert tail.start == 8 && tail.end == 13
	assert doc.arena.raw_text(head.cdr) or { panic(err) } == '(b c)'
}

fn test_source_ranges_of_empty_list_vector_and_quote() {
	for source in ['()', '#()', "'a", '`(a ,b)'] {
		doc := parse_one('\n ' + source)
		n := doc.arena.node(doc.forms[0]) or { panic(err) }
		assert n.start == 2 && n.end == source.len + 2
		assert n.line == 2 && n.column == 2
	}
}

fn test_source_positions_count_utf8_bytes() {
	doc := read_all('"λ"\r\n #\\😀\rx') or { panic(err) }
	character := doc.arena.node(doc.forms[1]) or { panic(err) }
	assert character.start == 7 && character.end == 13
	assert character.line == 2 && character.column == 2
	symbol := doc.arena.node(doc.forms[2]) or { panic(err) }
	assert symbol.start == 14
	assert symbol.line == 3 && symbol.column == 1
}

fn test_symbol_case_is_normalized_on_demand() {
	doc := parse_one('LiSt->VeCtOr')
	assert doc.arena.raw_text(doc.forms[0]) or { panic(err) } == 'LiSt->VeCtOr'
	assert doc.arena.symbol_name(doc.forms[0]) or { panic(err) } == 'list->vector'
	assert doc.arena.source_text() == 'LiSt->VeCtOr'
}

fn test_boolean_values() {
	for source, expected in {
		'#t': true
		'#T': true
		'#f': false
		'#F': false
	} {
		doc := parse_one(source)
		assert doc.arena.boolean_value(doc.forms[0]) or { panic(err) } == expected
		assert doc.arena.write(doc.forms[0]) or { panic(err) } == if expected { '#t' } else { '#f' }
	}
}

fn test_string_values_decode_escapes_and_preserve_utf8() {
	for source, expected in {
		'""':                ''
		'"hello"':           'hello'
		r'"a\"b"':           'a"b'
		r'"a\\b"':           'a\\b'
		'"λ 😀"':            'λ 😀'
		'"actual\nnewline"': 'actual\nnewline'
	} {
		doc := parse_one(source)
		assert doc.arena.string_value(doc.forms[0]) or { panic(err) } == expected
		assert doc.arena.write(doc.forms[0]) or { panic(err) } == source
	}
}

fn test_character_values() {
	for source, expected in {
		r'#\a':       `a`
		r'#\A':       `A`
		r'#\SPACE':   ` `
		r'#\NewLine': `\n`
		r'#\)':       `)`
		r'#\λ':       `λ`
		r'#\☃':       `☃`
		r'#\😀':      `😀`
		'#\\ ':       ` `
	} {
		doc := parse_one(source)
		assert doc.arena.character_value(doc.forms[0]) or { panic(err) } == expected, source
	}
}

fn test_numbers_retain_exact_validated_spelling() {
	for source in ['#E#XAB', '-3/4', '+i', '1e-2+3e+4i', '1#@2#', '9'.repeat(100000)] {
		doc := parse_one(source)
		assert doc.arena.node(doc.forms[0]) or { panic(err) }.kind == .number
		assert doc.arena.raw_text(doc.forms[0]) or { panic(err) } == source
		assert doc.arena.write(doc.forms[0]) or { panic(err) } == source
	}
}

fn test_lexical_errors_propagate_without_becoming_syntax_errors() {
	for source in ['(a #bad)', '"unfinished', r'"\q"', r'(a #\bad)'] {
		if _ := read_all(source) {
			assert false, 'expected lexical failure for ${source}'
		} else {
			assert err is lexer.LexError
		}
	}
}

fn test_invalid_utf8_is_rejected() {
	if _ := read_all([u8(0xff)].bytestr()) {
		assert false
	} else {
		assert err is lexer.LexError
	}
}

fn test_no_partial_document_is_returned_on_trailing_error() {
	assert !syntax_failure('a b c )').incomplete
	assert syntax_failure('a b c (').incomplete
}

fn test_public_accessors_reject_invalid_ids_and_wrong_types() {
	doc := parse_one('#(a)')
	for id in [no_node, NodeId(100000)] {
		if _ := doc.arena.node(id) {
			assert false
		}
		if _ := doc.arena.write(id) {
			assert false
		}
	}
	if _ := doc.arena.vector_at(doc.forms[0], -1) {
		assert false
	}
	if _ := doc.arena.vector_at(doc.forms[0], 1) {
		assert false
	}
	if _ := doc.arena.vector_at(nil_node, 0) {
		assert false
	}
	if _ := doc.arena.symbol_name(doc.forms[0]) {
		assert false
	}
	if _ := doc.arena.string_value(doc.forms[0]) {
		assert false
	}
	if _ := doc.arena.boolean_value(doc.forms[0]) {
		assert false
	}
	if _ := doc.arena.character_value(doc.forms[0]) {
		assert false
	}
}

fn test_public_accessors_reject_extreme_ids_and_vector_indices() {
	doc := read_all('#() #(a) #(b c) #(#(d e) #() f)') or { panic(err) }
	for id in [NodeId(-2147483648), no_node, NodeId(doc.arena.len()), NodeId(2147483647)] {
		if _ := doc.arena.node(id) {
			assert false
		}
		if _ := doc.arena.raw_text(id) {
			assert false
		}
		if _ := doc.arena.write(id) {
			assert false
		}
		if _ := doc.arena.symbol_name(id) {
			assert false
		}
		if _ := doc.arena.boolean_value(id) {
			assert false
		}
		if _ := doc.arena.character_value(id) {
			assert false
		}
		if _ := doc.arena.string_value(id) {
			assert false
		}
		if _ := doc.arena.vector_at(id, 0) {
			assert false
		}
	}
	for i, expected in [[]string{}, ['a'], ['b', 'c'], ['#(d e)', '#()', 'f']] {
		id := doc.forms[i]
		for index in [-2147483648, -1, expected.len, expected.len + 1, 2147483647] {
			if _ := doc.arena.vector_at(id, index) {
				assert false
			}
		}
		for index, spelling in expected {
			child := doc.arena.vector_at(id, index) or { panic(err) }
			assert doc.arena.write(child) or { panic(err) } == spelling
		}
	}
	assert doc.arena.write(doc.forms[3]) or { panic(err) } == '#(#(d e) #() f)'
}

fn test_abbreviation_batches_cross_arena_capacity_boundaries() {
	for count in [58, 59, 60, 61, 62, 63, 64, 65, 66, 122, 123, 124, 125, 126, 127, 128, 129, 130,
		250, 251, 252, 253, 254, 255, 256, 257, 258] {
		for prefix, name in {
			"'":  'quote'
			'`':  'quasiquote'
			',':  'unquote'
			',@': 'unquote-splicing'
		} {
			source := 'x '.repeat(count) + prefix + '\r\n' + 'x'
			doc := read_all(source) or { panic(err) }
			assert doc.forms.len == count + 1
			assert doc.arena.len() == count + 5
			root := doc.forms.last()
			outer := doc.arena.node(root) or { panic(err) }
			assert outer.start == count * 2
			assert outer.end == source.len
			assert outer.line == 1
			assert outer.column == count * 2 + 1
			assert outer.car < root && outer.cdr < root
			assert doc.arena.symbol_name(outer.car) or { panic(err) } == name
			argument := doc.arena.node(outer.cdr) or { panic(err) }
			assert argument.start == source.len - 1
			assert argument.line == 2 && argument.column == 1
			assert argument.car < outer.cdr
			assert argument.cdr == nil_node
			assert doc.arena.write(root) or { panic(err) } == '(${name} x)'
		}
	}
}

fn test_string_decoding_copies_bounded_runs_and_preserves_escaped_bytes() {
	for length in [0, 1, 3, 4, 5, 15, 16, 17, 63, 64, 65, 1024, 100000] {
		plain := 'a'.repeat(length) + 'λ😀\x00\r\n'
		for escaped, decoded in {
			'':        ''
			r'\"':     '"'
			r'\\':     '\\'
			r'\"\\\"': '"\\"'
		} {
			source := '"' + plain + escaped + plain + escaped + '" "later\\\\value"'
			doc := read_all(source) or { panic(err) }
			actual := doc.arena.string_value(doc.forms[0]) or { panic(err) }
			expected := plain.replace('\r\n', '\n') + decoded + plain.replace('\r\n', '\n') + decoded
			assert actual.len == expected.len, 'length ${length}, escape ${escaped.bytes()}'
			for index in 0 .. expected.len {
				assert actual[index] == expected[index], 'length ${length}, escape ${escaped.bytes()}, byte ${index}'
			}
			assert doc.arena.string_value(doc.forms[1]) or { panic(err) } == 'later\\value'
		}
	}
}

fn test_root_symbol_printing_and_names_share_validated_case_folding() {
	for length in [0, 1, 3, 4, 15, 16, 63, 64, 1024, 100000] {
		for spelling in ['a'.repeat(length) + 'Z', 'A' + 'b'.repeat(length), 'a'.repeat(length) + 'z'] {
			doc := parse_one(spelling)
			expected := spelling.to_lower()
			assert doc.arena.symbol_name(doc.forms[0]) or { panic(err) } == expected
			assert doc.arena.write(doc.forms[0]) or { panic(err) } == expected
		}
	}
}

fn test_ids_and_node_values_survive_arena_growth() {
	source := '(early)\n' + '(later 123)\n'.repeat(10000)
	doc := read_all(source) or { panic(err) }
	assert doc.forms.len == 10001
	assert doc.arena.write(doc.forms[0]) or { panic(err) } == '(early)'
	assert doc.arena.write(doc.forms.last()) or { panic(err) } == '(later 123)'
	assert doc.arena.raw_text(doc.forms[0]) or { panic(err) } == '(early)'
	for id in 0 .. doc.arena.len() {
		n := doc.arena.stored(NodeId(id))
		if n.kind == .pair {
			assert n.car >= 0 && int(n.car) < doc.arena.len(), '${id}'
			assert n.cdr >= 0 && int(n.cdr) < doc.arena.len(), '${id}'
		}
	}
}

fn test_long_flat_list_uses_iteration() {
	source := '(' + 'a '.repeat(30000) + ')'
	doc := parse_one(source)
	assert doc.arena.len() == 60001
	printed := doc.arena.write(doc.forms[0]) or { panic(err) }
	assert printed == '(' + 'a '.repeat(29999) + 'a)'
}

fn test_large_vector_uses_flat_element_storage() {
	source := '#(' + '1 '.repeat(30000) + ')'
	doc := parse_one(source)
	assert doc.arena.elements.len == 30000
	assert doc.arena.len() == 30002
	assert doc.arena.raw_text(doc.arena.vector_at(doc.forms[0], 29999) or { panic(err) }) or { panic(err) } == '1'
}

fn test_nesting_limit_returns_a_located_error() {
	for source in ['('.repeat(max_depth + 2) + 'x' + ')'.repeat(max_depth + 2),
		"'".repeat(max_depth + 2) + 'x', '#('.repeat(max_depth + 2) + 'x' + ')'.repeat(max_depth + 2)] {
		err := syntax_failure(source)
		assert !err.incomplete
		assert err.line == 1
		assert err.column > 1
	}
}

fn test_deep_but_allowed_data_prints_successfully() {
	for source in ['('.repeat(max_depth) + 'x' + ')'.repeat(max_depth), "'".repeat(max_depth) + 'x'] {
		doc := parse_one(source)
		printed := doc.arena.write(doc.forms[0]) or { panic(err) }
		assert printed.len > 0
	}
}

fn test_print_read_print_is_stable() {
	for source in ['(A (b . C) . ())', "''(a #(B #T) . c)", '`(a ,b ,@c)', '#(1 "a\\\"b" #\\😀 ())',
		'(a . (b . (c . d)))'] {
		once := print_one(source)
		assert print_one(once) == once, source
	}
}

fn test_r5rs_program_is_read_without_evaluating_it() {
	source := '(define (sum-to n)\n  (if (= n 0) 0 (+ n (sum-to (- n 1)))))\n(sum-to 4)'
	doc := read_all(source) or { panic(err) }
	assert doc.forms.len == 2
	assert doc.arena.write(doc.forms[0]) or { panic(err) } == '(define (sum-to n) (if (= n 0) 0 (+ n (sum-to (- n 1)))))'
	assert doc.arena.write(doc.forms[1]) or { panic(err) } == '(sum-to 4)'
}

fn test_generated_datum_combinations_round_trip() {
	for atom in ['a', '123', '#T', '"text"', r'#\λ', '()', '#()'] {
		for source in ['(${atom} tail)', '(${atom} . tail)', '#(${atom} #(${atom}) ())',
			"'(${atom} . (${atom}))", '`(,${atom} ,@(${atom}))'] {
			printed := print_one(source)
			assert print_one(printed) == printed, source
		}
	}
}

fn test_every_truncated_prefix_is_handled() {
	for fixture in ["'(a #(1 2) . b)", '#((a . b) #() "x")', '(a . (b c))', '`(a ,b ,@c)',
		r'"escaped \"quote\""'] {
		for end := 0; end <= fixture.len; end++ {
			source := fixture[..end]
			if doc := read_all(source) {
				for root in doc.forms {
					printed := doc.arena.write(root) or { panic(err) }
					assert print_one(printed) == printed
				}
			} else {
				assert err is ReadError || err is lexer.LexError
			}
		}
	}
}

fn test_deterministic_random_input_never_panics() {
	mut state := u32(19591113)
	for trial in 0 .. 1000 {
		mut bytes := []u8{len: trial % 64}
		for i := 0; i < bytes.len; i++ {
			state = state * u32(1664525) + u32(1013904223)
			bytes[i] = u8((state >> 16) & 0x7f)
		}
		source := bytes.bytestr()
		if doc := read_all(source) {
			for root in doc.forms {
				n := doc.arena.node(root) or { panic(err) }
				assert n.start >= 0 && n.end <= source.len
				assert n.line >= 1 && n.column >= 1
				printed := doc.arena.write(root) or { panic(err) }
				assert print_one(printed) == printed
			}
		} else {
			assert err is ReadError || err is lexer.LexError
		}
	}
}

fn test_compound_scratch_reuses_only_its_live_prefix() {
	for width in [0, 1, 2, 7, 8, 15, 16, 31, 32, 63, 64, 65, 127, 128, 129, 255, 256, 257, 511,
		512, 513, 1023, 1024, 1025] {
		wide := 'x '.repeat(width)
		source := '(head #(${wide}#(a b)) (anchor ${wide}. tail) #() last) #(end)'
		doc := read_all(source) or { panic('${width}: ${err}') }
		assert doc.forms.len == 2
		first := doc.arena.write(doc.forms[0]) or { panic(err) }
		assert print_one(first) == first
		assert doc.arena.write(doc.forms[1]) or { panic(err) } == '#(end)'
	}
}

fn test_flat_arena_links_are_initialized_and_acyclic() {
	source := "'(#(a (b . c) #()) . (d e)) " + '(' + 'x '.repeat(2048) + ')'
	doc := read_all(source) or { panic(err) }
	for index := 1; index < doc.arena.len(); index++ {
		id := NodeId(index)
		n := doc.arena.node(id) or { panic(err) }
		assert n.start >= 0 && n.end <= source.len && n.end > n.start
		if n.kind == .pair {
			assert n.car >= 0 && n.car < id
			assert n.cdr >= 0 && n.cdr < id
		} else if n.kind == .vector {
			for item := 0; item < n.count; item++ {
				child := doc.arena.vector_at(id, item) or { panic(err) }
				assert child >= 0 && child < id
			}
		}
	}
}

fn test_public_node_view_preserves_typed_payload_fields() {
	doc := read_all('(a . b) #(a b) #() 123') or { panic(err) }
	pair := doc.arena.node(doc.forms[0]) or { panic(err) }
	assert pair.car != no_node && pair.cdr != no_node
	assert pair.first == 0 && pair.count == 0
	vector := doc.arena.node(doc.forms[1]) or { panic(err) }
	assert vector.car == no_node && vector.cdr == no_node
	assert vector.count == 2
	assert doc.arena.node(doc.forms[2]) or { panic(err) }.count == 0
	number := doc.arena.node(doc.forms[3]) or { panic(err) }
	assert number.car == no_node && number.cdr == no_node
	assert number.first == 0 && number.count == 0
}

fn test_pair_tail_source_ranges_survive_reverse_construction() {
	doc := parse_one('(first (inner) third)')
	mut id := doc.forms[0]
	for expected in ['(first (inner) third)', '(inner) third)', 'third)'] {
		assert doc.arena.raw_text(id) or { panic(err) } == expected
		id = doc.arena.node(id) or { panic(err) }.cdr
	}
	assert id == nil_node
}

fn test_large_final_lists_with_dotted_tails_and_following_forms() {
	for tail in ['tail', '()', '(a b)', '#(1 2)'] {
		source := '(' + 'x '.repeat(1024) + '. ' + tail + ')'
		for suffix in ['', ' #t', ' (after)', ' ; trailing comment'] {
			doc := read_all(source + suffix) or { panic(err) }
			printed := doc.arena.write(doc.forms[0]) or { panic(err) }
			assert print_one(printed) == printed
		}
	}
}

fn test_bulk_printing_handles_short_and_long_atoms() {
	for length := 0; length < 12; length++ {
		text := 'x'.repeat(length)
		assert print_one('"${text}"') == '"${text}"'
		assert print_one('("${text}" "${text}")') == '("${text}" "${text}")'
		if length > 0 {
			assert print_one('(${text.to_upper()})') == '(${text})'
		}
	}
	text := 'AbCdEf'.repeat(20000)
	doc := parse_one('(before ' + text + ' after)')
	assert doc.arena.write(doc.forms[0]) or { panic(err) } == '(before ' + text.to_lower() + ' after)'
	assert print_one('"' + text + '"') == '"' + text + '"'
}

fn test_bulk_printing_preserves_utf8_and_embedded_nul() {
	text := 'λ😀☃'.repeat(10000) + [u8(0)].bytestr() + 'end'
	source := '("' + text + '" #\\😀)'
	assert print_one(source) == source
}

fn test_default_empty_arena_rejects_access() {
	a := DatumArena{}
	if _ := a.node(nil_node) {
		assert false
	}
	if _ := a.write(nil_node) {
		assert false
	}
	if _ := a.vector_at(nil_node, 0) {
		assert false
	}
}

fn assert_node_positions_match_scanner(source string) {
	mut scanner := lexer.new_scanner(source) or { panic(err) }
	mut origins := map[int]lexer.TokenSpan{}
	for {
		span := scanner.next() or { panic(err) }
		if span.kind == .eof { break }
		origins[span.start] = span
	}
	doc := read_all(source) or { panic(err) }
	for i := 1; i < doc.arena.len(); i++ {
		n := doc.arena.node(NodeId(i)) or { panic(err) }
		assert n.start in origins, '${i}: ${n}'
		expected := origins[n.start]
		assert n.line == expected.line, '${i}: ${n}'
		assert n.column == expected.column, '${i}: ${n}'
	}
}

fn test_shared_line_index_handles_sparse_and_closing_only_lines() {
	for ending in ['\n', '\r', '\r\n'] {
		source := '; comment${ending}${ending}(${ending} FIRST${ending} (second${ending} . third${ending})${ending} #(fourth${ending} fifth${ending})${ending})'
		assert_node_positions_match_scanner(source)
	}
	assert_node_positions_match_scanner('; empty\n'.repeat(1000) + "'\n(A\n#(B\nC))\n")
}

fn test_shared_line_index_handles_multiline_literals_and_abbreviations() {
	for source in ['(first "λ\n😀\nend"\n last)', '#\\\r\r\nx', '#\\\n\ny', "'\n`\n(,\nA ,@\n#(B))",
		'(#\\😀\r\n#\\SPACE\r#\\NewLine)'] {
		assert_node_positions_match_scanner(source)
	}
}

fn test_repeated_documents_keep_independent_owned_storage() {
	first := parse_one('(First #(Second Third))')
	for width in [64, 65, 255, 256, 257, 1024, 4096, 8192] {
		doc := parse_one('(' + 'later '.repeat(width) + ')')
		assert doc.arena.len() == 2 * width + 1
		assert first.arena.write(first.forms[0]) or { panic(err) } == '(first #(second third))'
	}
}

fn test_every_atomic_child_retains_the_exact_nesting_limit() {
	for atom in ['name', '123', '#t', r'#\space', '"text"'] {
		for prefix in ['(', '#(', "'"] {
			suffix := if prefix == "'" { '' } else { ')' }
			valid := prefix.repeat(max_depth) + atom + suffix.repeat(max_depth)
			assert read_all(valid) or { panic(err) }.forms.len == 1
			invalid := prefix.repeat(max_depth + 1) + atom + suffix.repeat(max_depth + 1)
			failure := syntax_failure(invalid)
			assert failure.offset == prefix.len * (max_depth + 1)
			assert failure.column == failure.offset + 1
			assert !failure.incomplete
		}
		dotted := '(x . '.repeat(max_depth + 1) + atom + ')'.repeat(max_depth + 1)
		// The first atom of the over-deep pair precedes its dotted tail.
		assert syntax_failure(dotted).offset == 5 * max_depth + 1
	}
}
