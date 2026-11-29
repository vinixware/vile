module lexer

fn test_reader_directives_are_stateful_but_do_not_change_span_shape() {
	source := 'Foo #!no-fold-case Foo #!r6rs BAR #!fold-case FOO'
	mut s := new_scanner(source) or { panic(err.msg()) }
	for expected in [false, true, true, false] {
		span := s.next() or { panic(err.msg()) }
		assert span.kind == .identifier
		assert (s.token_flags() & token_preserve_case != 0) == expected
	}
	assert s.next() or { panic(err.msg()) }.kind == .eof
	assert s.fold_case()
	assert sizeof(TokenSpan) == 40
	mut nofold := new_scanner('ABC', fold_case: false) or { panic(err.msg()) }
	assert nofold.next() or { panic(err.msg()) }.kind == .identifier
	assert !nofold.fold_case()
}

fn test_new_hash_forms_preserve_original_token_spans() {
	for item in ['#u8(', '#vu8(', '#U8(', '#VU8('] {
		mut s := new_scanner(item) or { panic(err.msg()) }
		assert s.next() or { panic(err.msg()) } == TokenSpan{.bytevector_start, 0, item.len, 1, 1}
	}
	for item in ['#true', '#TRUE', '#false', '#False'] {
		mut s := new_scanner(item) or { panic(err.msg()) }
		t := s.next() or { panic(err.msg()) }
		assert t.kind == .boolean
		assert t.text(item) == item
	}
	for item in ['#0=', '#0000=', '#123456789012345678901234567890='] {
		mut s := new_scanner(item) or { panic(err.msg()) }
		assert s.next() or { panic(err.msg()) }.kind == .label_definition
	}
	mut s := new_scanner('#000# #;') or { panic(err.msg()) }
	assert s.next() or { panic(err.msg()) }.kind == .label_reference
	assert s.next() or { panic(err.msg()) }.kind == .datum_comment
}

fn test_nested_block_comments_count_logical_line_endings_without_recursion() {
	source := '#| a #| ignored " \\ |#\r\n\t#| third |#\r\xC2\x85 fourth |# x'
	mut s := new_scanner(source) or { panic(err.msg()) }
	t := s.next() or { panic(err.msg()) }
	assert t.kind == .identifier
	assert t.line == 3
	assert t.column == 12
	mut deep := new_scanner('#|'.repeat(5000) + '|#'.repeat(5000) + ' x') or { panic(err.msg()) }
	assert deep.next() or { panic(err.msg()) }.kind == .identifier
	mut unfinished := new_scanner(' \r\n#| unfinished') or { panic(err.msg()) }
	if _ := unfinished.next() {
		assert false
	} else {
		assert err is LexError
		if err is LexError {
			assert err.incomplete
			assert err.line == 2
			assert err.column == 1
		}
	}
}

fn test_scalar_and_hex_escapes_and_peculiar_identifiers_are_lexical_not_numbers() {
	for item in [r'|A B|', r'||', r'|\x0;A|', r'\x31;name', r'a\x20;b', 'λ', 'Straße', '😀',
		'@foo', '+@foo', '+foo', '-.foo', '..', '....'] {
		mut s := new_scanner(item) or { panic(err.msg()) }
		assert s.next() or { panic(err.msg()) }.kind == .identifier, item
	}
	for item in ['+inf.0', '-nan.0', '1+inf.0i'] {
		mut s := new_scanner(item) or { panic(err.msg()) }
		assert s.next() or { panic(err.msg()) }.kind == .number, item
	}
	for item in [r'\xD800;', r'|\x110000;|', r'|\x;|', r'"\q"', '#trueX', '#!unknown', '#!fold-caseX',
		'1foo', '.1foo', '+.1foo'] {
		mut s := new_scanner(item) or { panic(err.msg()) }
		if t := s.next() {
			assert false, 'unexpected ${t} for ${item}'
		} else {
			assert err is LexError
		}
	}
}

fn test_utf8_line_ending_markers_stop_ascii_comment_and_string_blocks() {
	for pad in [0, 1, 15, 16, 17, 31, 64] {
		for ending in ['\xC2\x85', '\xE2\x80\xA8'] {
			source := ';' + 'a'.repeat(pad) + ending + 'x'
			mut s := new_scanner(source) or { panic(err.msg()) }
			t := s.next() or { panic(err.msg()) }
			assert t.kind == .identifier
			assert t.line == 2
			assert t.column == 1
			mut text := new_scanner('"' + 'a'.repeat(pad) + ending + 'b"') or { panic(err.msg()) }
			assert text.next() or { panic(err.msg()) }.kind == .string_literal
			assert text.token_flags() & token_string_extended != 0
		}
	}
}

fn test_barred_escape_grammar_distinguishes_literal_slashes_and_quotes() {
	for text in [r'|\\|', r'|\"|', r'|\v|', r'|\f|'] {
		mut s := new_scanner(text) or { panic(err.msg()) }
		if _ := s.next() {
			assert false, text
		} else {
			assert err is LexError
		}
	}
	for text in [r'|\x5c;|', r'|"|', r'|\a\b\t\n\r\||'] {
		mut s := new_scanner(text) or { panic(err.msg()) }
		assert s.next() or { panic(err.msg()) }.kind == .identifier
	}
}

fn test_mixed_case_directives_are_atmosphere_and_require_a_real_delimiter() {
	mut s := new_scanner('#!NO-FOLD-CASE Foo #!R6RS BAR #!fOlD-cAsE BAZ') or { panic(err.msg()) }
	for expected in [false, false, true] {
		assert s.next() or { panic(err.msg()) }.kind == .identifier
		assert s.fold_case() == expected
	}
	for source in ['#!FOLD-CASE#!NO-FOLD-CASE x', '#!NO-FOLD-CASE#;x y', '#!fold-case#|x|# y',
		'#!FOLD-CASEX x', '#!NO-FOLD-CASEX x'] {
		mut bad := new_scanner(source) or { panic(err.msg()) }
		if _ := bad.next() {
			assert false, source
		} else {
			assert err is LexError
			if err is LexError {
				assert !err.incomplete
				assert err.offset == 0
			}
		}
	}
	for ending in ['', ' ', ';comment', '(', '|Foo|'] {
		mut accepted := new_scanner('#!FoLd-CaSe' + ending) or { panic(err.msg()) }
		accepted.next() or { panic(err.msg()) }
		assert accepted.fold_case()
	}
}
