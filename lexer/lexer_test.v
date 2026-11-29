module lexer

fn token_kinds(source string) []TokenKind {
	tokens := tokenize(source) or { panic(err) }
	return tokens.map(it.kind)
}

fn assert_one(source string, kind TokenKind) {
	tokens := tokenize(source) or { panic('${source}: ${err}') }
	assert tokens.len == 2, source
	assert tokens[0].kind == kind, source
	assert tokens[0].lexeme == source, source
	assert tokens[0].start == 0
	assert tokens[0].end == source.len
	assert tokens[1].kind == .eof
	assert tokens[1].start == source.len
	assert tokens[1].end == source.len
}

fn assert_invalid(source string) LexError {
	if tokens := tokenize(source) {
		assert false, 'expected a lexical error for ${source}, got ${tokens}'
	} else {
		if err is LexError {
			return err
		}
		assert false, 'unexpected error type: ${err}'
	}
	return LexError{}
}

fn test_empty_source_has_only_eof() {
	tokens := tokenize('') or { panic(err) }
	assert tokens == [Token{ kind: .eof, line: 1, column: 1 }]
}

fn test_simple_addition() {
	tokens := tokenize('(+ 12 3)') or { panic(err) }
	assert tokens.map(it.kind) == [.lparen, .identifier, .number, .number, .rparen, .eof]
	assert tokens.map(it.lexeme) == ['(', '+', '12', '3', ')', '']
	assert tokens.map(it.start) == [0, 1, 3, 6, 7, 8]
	assert tokens.map(it.end) == [1, 2, 5, 7, 8, 8]
	assert tokens.map(it.column) == [1, 2, 4, 7, 8, 9]
}

fn test_nested_addition() {
	assert token_kinds('(+ 2 (+ 3 4))') == [.lparen, .identifier, .number, .lparen, .identifier,
		.number, .number, .rparen, .rparen, .eof]
}

fn test_identifiers_from_r5rs() {
	for text in ['lambda', 'q', 'list->vector', 'soup', '+', 'V17a', '<=?', 'a34kTMNs',
		'the-word-recursion-has-many-meanings', '-', '...', 'set!', 'let*', 'call/cc', '<=', '=>',
		'a.b', 'a@b', 'a+-2', 'nil', 'true', 'false', 'i', 'inf.0', 'nan.0', '+foo', '-foo', '..',
		'.foo', '@foo', '+@foo', '.@foo', 'λ', 'café', '|name|'] {
		assert_one(text, .identifier)
	}
}

fn test_every_initial_identifier_punctuation() {
	for c in '!\$%&*/:<=>?^_~' {
		assert_one(c.ascii_str(), .identifier)
		assert_one(c.ascii_str() + 'x42', .identifier)
	}
}

fn test_keyword_names_are_identifiers() {
	for text in ['quote', 'lambda', 'if', 'set!', 'begin', 'cond', 'and', 'or', 'case', 'let',
		'let*', 'letrec', 'do', 'delay', 'quasiquote', 'define', 'define-syntax', 'syntax-rules',
		'else', 'unquote', 'unquote-splicing'] {
		assert_one(text, .identifier)
	}
}

fn test_identifier_case_is_preserved() {
	assert_one('MiXeD-Case?', .identifier)
}

fn test_invalid_identifiers() {
	for text in ['42foo', '1+', 'a#b', 'a\\b'] {
		assert_invalid(text)
	}
}

fn test_dot_and_ellipsis() {
	assert_one('.', .dot)
	assert_one('...', .identifier)
	assert token_kinds('(a . b)') == [.lparen, .identifier, .dot, .identifier, .rparen, .eof]
}

fn test_reserved_characters_are_rejected() {
	for text in ['[', ']', '{', '}', '|', '[a]', '{a}'] {
		assert_invalid(text)
	}
}

fn test_quote_prefixes() {
	assert token_kinds("'` , ,@ '(x)") == [.quote, .quasiquote, .unquote, .unquote_splicing, .quote,
		.lparen, .identifier, .rparen, .eof]
}

fn test_consecutive_quote_prefixes() {
	assert token_kinds("''x") == [.quote, .quote, .identifier, .eof]
	assert token_kinds(',@x') == [.unquote_splicing, .identifier, .eof]
}

fn test_vector_start() {
	assert token_kinds('#(1 #(2) a)') == [.vector_start, .number, .vector_start, .number, .rparen,
		.identifier, .rparen, .eof]
}

fn test_lexer_does_not_check_parenthesis_balance() {
	assert token_kinds('(()') == [.lparen, .lparen, .rparen, .eof]
	assert token_kinds(')') == [.rparen, .eof]
	assert token_kinds('#(') == [.vector_start, .eof]
}

fn test_booleans() {
	for text in ['#t', '#f', '#T', '#F'] {
		assert_one(text, .boolean)
	}
}

fn test_boolean_tokens_terminate_themselves() {
	assert token_kinds('#t#f') == [.boolean, .boolean, .eof]
	assert token_kinds('#tfoo') == [.boolean, .identifier, .eof]
	assert token_kinds("#f'x") == [.boolean, .quote, .identifier, .eof]
}

fn test_whitespace() {
	for text in [' ', '\t', '\n', '\r', '\r\n', '\v', '\f', ' \t\n\r\v\f '] {
		assert token_kinds(text) == [.eof]
		assert token_kinds('1${text}2') == [.number, .number, .eof]
	}
}

fn test_comments_at_end_of_input() {
	for text in [';', ';;; hello', '; () #t " \' \\ λ'] {
		assert token_kinds(text) == [.eof]
	}
	assert token_kinds('42;ignored') == [.number, .eof]
}

fn test_comments_end_at_each_line_ending() {
	for ending in ['\n', '\r', '\r\n'] {
		tokens := tokenize('1; ignored${ending}2') or { panic(err) }
		assert tokens.map(it.kind) == [.number, .number, .eof]
		assert tokens[1].line == 2
		assert tokens[1].column == 1
	}
}

fn test_comment_does_not_join_atoms() {
	tokens := tokenize('ab; ignored\ncd 12; ignored\n34') or { panic(err) }
	assert tokens.map(it.lexeme) == ['ab', 'cd', '12', '34', '']
}

fn test_strings() {
	for text in ['""', '"hello"', '"a b"', '"(; #t ,@)"', '"λ ☃ 😀"', '"actual\nnewline"',
		'"actual\ttab"', '"actual\r\nnewline"', r'"escaped \"quote\""', r'"backslash \\"'] {
		assert_one(text, .string_literal)
	}
}

fn test_adjacent_strings_and_atoms() {
	assert token_kinds('"a""b"x"c"') == [.string_literal, .string_literal, .identifier,
		.string_literal, .eof]
}

fn test_invalid_string_escapes() {
	for text in [r'"\q"', r'"\z"', r'"\xg;"', r'"\x;"', r'"\x110000;"', r'"\0"'] {
		err := assert_invalid(text)
		assert err.offset == 1, text
		assert err.line == 1
		assert err.column == 2
	}
}

fn test_unterminated_strings() {
	for text in ['"', '"hello', '"hello\\', r'"\"'] {
		err := assert_invalid(text)
		assert err.offset == 0
		assert err.line == 1
		assert err.column == 1
	}
}

fn test_characters() {
	for text in [r'#\a', r'#\A', r'#\0', r'#\(', r'#\)', r'#\;', r'#\"', r'#\\', r"#\'",
		r'#\' + u8(0x60).ascii_str(), r'#\,', r'#\#', r'#\@', r'#\[', r'#\]', r'#\{', r'#\}', r'#\|',
		r'#\λ', r'#\☃', r'#\😀', r'#\space', r'#\SPACE', r'#\NewLine', '#\\ ', '#\\\t', '#\\\n',
		'#\\\r'] {
		assert_one(text, .character)
	}
}

fn test_character_delimiters_remain_inside_token() {
	assert token_kinds(r'(#\) #\; #\")') == [.lparen, .character, .character, .character, .rparen,
		.eof]
}

fn test_invalid_character_names_and_termination() {
	for text in [r'#\', r'#\ab', r'#\spaceX', r'#\newlineX', r'#\x110000', r'#\a#t', r"#\a'x",
		r'#\λx', '#\\ x'] {
		assert_invalid(text)
	}
}

fn test_invalid_hash_syntax() {
	for text in ['#', '#z', '#!', '#|comment', '#\\'] {
		assert_invalid(text)
	}
}

fn test_atoms_require_delimiters() {
	for text in ["a'x", "1'x", 'a`x', '1`x', 'a,x', '1,x', 'a#(1)', '1#t', '.#t', '...#f'] {
		assert_invalid(text)
	}
}

fn test_locations_across_lines() {
	tokens := tokenize('  (foo\n\t42)\r\n#t\rx') or { panic(err) }
	assert tokens.map(it.line) == [1, 1, 2, 2, 3, 4, 4]
	assert tokens.map(it.column) == [3, 4, 2, 4, 1, 1, 2]
	assert tokens.map(it.start) == [2, 3, 8, 10, 13, 16, 17]
	assert tokens.map(it.end) == [3, 6, 10, 11, 15, 17, 17]
}

fn test_locations_after_multiline_string() {
	tokens := tokenize('"a\r\nb" x') or { panic(err) }
	assert tokens[1].lexeme == 'x'
	assert tokens[1].line == 2
	assert tokens[1].column == 4
	assert tokens[1].start == 7
}

fn test_locations_count_utf8_bytes() {
	tokens := tokenize('"λ" #\\😀 x') or { panic(err) }
	assert tokens.map(it.start) == [0, 5, 12, 13]
	assert tokens.map(it.column) == [1, 6, 13, 14]
}

fn test_error_location_after_comments() {
	err := assert_invalid('; comment\r\n  #bad')
	assert err.offset == 13
	assert err.line == 2
	assert err.column == 3
	assert err.msg().starts_with('2:3: ')
}

fn test_unterminated_string_points_to_its_opening() {
	err := assert_invalid('\n  "hello\nworld')
	assert err.offset == 3
	assert err.line == 2
	assert err.column == 3
}

fn test_escape_error_points_to_backslash() {
	err := assert_invalid('\n"first\nsecond\\q"')
	assert err.offset == 14
	assert err.line == 3
	assert err.column == 7
}

fn test_missing_character_points_to_hash() {
	err := assert_invalid('\n #\\')
	assert err.offset == 2
	assert err.line == 2
	assert err.column == 2
}

fn test_invalid_utf8_returns_error() {
	for bytes in [[u8(0xff)], [u8(0xc0), 0xaf], [u8(0xe2), 0x82], [u8(0xed), 0xa0, 0x80]] {
		assert_invalid(bytes.bytestr())
	}
}

fn test_nul_is_not_whitespace() {
	assert_invalid([u8(0)].bytestr())
	assert_one('"' + [u8(0)].bytestr() + '"', .string_literal)
}

fn test_r5rs_factorial_program() {
	source := '; factorial\n(define fact\n  (lambda (n)\n    (if (= n 0)\n        1\n        (* n (fact (- n 1))))))\n(fact 5)'
	tokens := tokenize(source) or { panic(err) }
	assert tokens.filter(it.kind == .number).map(it.lexeme) == ['0', '1', '1', '5']
	assert tokens.filter(it.kind == .identifier).map(it.lexeme) == ['define', 'fact', 'lambda',
		'n', 'if', '=', 'n', '*', 'n', 'fact', '-', 'n', 'fact']
	assert tokens.last().kind == .eof
}

fn test_independent_tokenizations() {
	first := tokenize('one') or { panic(err) }
	second := tokenize('\n two') or { panic(err) }
	assert first[0].lexeme == 'one'
	assert first[0].line == 1
	assert second[0].lexeme == 'two'
	assert second[0].line == 2
	assert second[0].column == 2
}

fn test_large_flat_input_and_deep_parentheses() {
	tokens := tokenize('(1)'.repeat(10000)) or { panic(err) }
	assert tokens.len == 30001
	assert token_kinds('('.repeat(20000)).len == 20001
	assert_one('a'.repeat(100000), .identifier)
	assert_one('9'.repeat(100000), .number)
	assert_one('"' + 'x'.repeat(100000) + '"', .string_literal)
}

fn test_long_identifier_preserves_final_punctuation_and_location() {
	source := '\n\t' + 'Abc012-+.@!?'.repeat(32768) + 'z'
	tokens := tokenize(source) or { panic(err) }
	assert tokens.map(it.kind) == [.identifier, .eof]
	assert tokens[0].lexeme == source[2..]
	assert tokens[0].start == 2
	assert tokens[0].end == source.len
	assert tokens[0].line == 2
	assert tokens[0].column == 2
	assert tokens[1].column == source.len
}

fn test_long_identifier_rejects_invalid_final_byte() {
	err := assert_invalid('a'.repeat(262144) + '@bad#')
	assert err.offset == 0
	assert err.line == 1
	assert err.column == 1
}

fn test_tokens_survive_independent_scans() {
	tokens := tokenize('(AbC #T "hello" #\\NewLine)') or { panic(err) }
	for _ in 0 .. 100 {
		tokenize('(other #f "different")') or { panic(err) }
	}
	assert tokens.map(it.lexeme) == ['(', 'AbC', '#T', '"hello"', r'#\NewLine', ')', '']
}

fn test_all_atom_delimiters() {
	for atom in ['hello', '+', '-', '...', '.', '123', '-1/2', '#xFF', r'#\a'] {
		for delimiter in [' ', '\t', '\n', '\r', '\r\n', '\v', '\f', '(', ')', '""', '; comment'] {
			tokens := tokenize(atom + delimiter) or { panic('${atom}${delimiter}: ${err}') }
			assert tokens[0].lexeme == atom
			assert tokens[0].end == atom.len
		}
	}
}

fn test_all_ascii_letters_can_start_identifiers() {
	for c in 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ' {
		assert_one(c.ascii_str(), .identifier)
		assert_one(c.ascii_str() + '0-+@.?!', .identifier)
	}
}

fn test_whitespace_and_comments_preserve_all_token_spellings() {
	spellings := ['(', 'define', 'x', "'", '#(', '#t', '-12/3', r'#\space', '"a b"', ')', ')']
	for separator in [' ', '\t', '\n', '\r\n', '; comment\n'] {
		tokens := tokenize(spellings.join(separator)) or { panic(err) }
		assert tokens[..tokens.len - 1].map(it.lexeme) == spellings
	}
}

fn assert_span_invariants(source string, tokens []Token) {
	assert tokens.len > 0
	assert tokens.last().kind == .eof
	mut previous_end := 0
	for i, token in tokens {
		assert token.start >= previous_end
		assert token.end >= token.start
		assert token.end <= source.len
		assert token.lexeme == source[token.start..token.end]
		assert token.kind != .eof || i == tokens.len - 1
		assert token.end > token.start || token.kind == .eof
		prefix := source[..token.start].replace('\r\n', '\n').replace('\r', '\n')
		lines := prefix.split('\n')
		assert token.line == lines.len
		assert token.column == lines.last().len + 1
		previous_end = token.end
	}
	assert tokens.last().start == source.len
	assert tokens.last().end == source.len
}

fn test_token_span_invariants_on_mixed_input() {
	for source in ['', '(+ 12 3)', '; comments\r\n"λ\n😀" #\\☃\rx', "'(#t . #f)", '`(x ,y ,@z)',
		'#(#e#x1A #\\) "a\\\\b")', '#\\\n\n#\\\r\r\n#\\space'] {
		tokens := tokenize(source) or { panic('${source}: ${err}') }
		assert_span_invariants(source, tokens)
	}
}

fn test_truncated_inputs_return_tokens_or_located_errors() {
	for fixture in ['(+ 123 -4/5)', '#e#x1a+bi', r'"escaped \"quote\""', r'#\newline', "'(#t . #f)",
		'; comment\r\n#(1 2)'] {
		for end in 0 .. fixture.len + 1 {
			source := fixture[..end]
			if tokens := tokenize(source) {
				assert_span_invariants(source, tokens)
			} else {
				assert err is LexError
				if err is LexError {
					assert err.offset >= 0 && err.offset <= source.len
					assert err.line >= 1 && err.column >= 1
				}
			}
		}
	}
}

fn test_deterministic_random_ascii_input_never_panics() {
	// Fixed seed and bounded input make this reproducible. Check independent
	// source-span invariants on success, and structured errors on failure.
	mut state := u32(20261113)
	for trial in 0 .. 2000 {
		mut bytes := []u8{}
		for _ in 0 .. trial % 48 {
			state = state * u32(1664525) + u32(1013904223)
			bytes << u8((state >> 16) & 0x7f)
		}
		source := bytes.bytestr()
		if tokens := tokenize(source) {
			assert_span_invariants(source, tokens)
		} else {
			assert err is LexError
			if err is LexError {
				assert err.offset >= 0 && err.offset <= source.len
				assert err.line >= 1 && err.column >= 1
			}
		}
	}
}
