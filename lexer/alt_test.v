module lexer

fn alt_tokens(source string) []AltToken {
	mut scanner := new_alt_scanner(source) or { panic(err) }
	mut tokens := []AltToken{}
	for {
		token := scanner.next() or { panic('${source}: ${err}') }
		tokens << token
		if token.span.kind == .eof { break }
	}
	assert scanner.next() or { panic(err) } == tokens.last()
	return tokens
}

fn test_alt_scanner_definition_assignment_equality_and_colon_names() {
	source := 'x:=1 x=2 x==2 foo:bar : :name'
	expected := ['x', ':=', '1', 'x', '=', '2', 'x', '==', '2', 'foo:bar', ':', ':name', '']
	tokens := alt_tokens(source)
	assert tokens.len == expected.len
	for i, token in tokens {
		assert token.text(source) == expected[i]
	}
	for i in [1, 4, 7] {
		assert tokens[i].operator
	}
	for i in [9, 10, 11] {
		assert !tokens[i].operator
	}
	assert tokens[1].span.start == 1 && tokens[1].span.end == 3
}

fn test_alt_scanner_splits_calls_operators_and_brackets_without_copying_spans() {
	source := 'f(a+b, [2*3,-4], x!=y && !#f)'
	expected := ['f', '(', 'a', '+', 'b', ',', '[', '2', '*', '3', ',', '-4', ']', ',', 'x', '!=',
		'y', '&&', '!', '#f', ')', '']
	tokens := alt_tokens(source)
	assert tokens.len == expected.len
	mut end := 0
	for i, token in tokens {
		assert token.text(source) == expected[i], '${i}: ${token}'
		assert token.span.start >= end
		assert source[token.span.start..token.span.end] == expected[i]
		assert token.span.line == 1
		assert token.span.column == token.span.start + 1
		end = token.span.end
	}
	assert tokens[6].bracket && tokens[12].bracket
	assert tokens[3].operator && tokens[15].operator
	assert !tokens[11].operator
}

fn test_alt_scanner_preserves_standard_procedure_and_keyword_names() {
	for name in ['sum-loop', 'set!', 'vector-set!', 'string->list', 'exact->inexact', 'char=?',
		'char<=?', 'string-ci>=?', 'let*', 'letrec*', 'let*-values', 'call/cc', 'LET*', 'LETREC*',
		'CALL/CC', '=>', '...', 'a.b@c'] {
		source := name + '(x)'
		tokens := alt_tokens(source)
		assert tokens[0].span.kind == .identifier
		assert !tokens[0].operator, name
		assert tokens[0].text(source) == name, name
		assert tokens.len == 5, '${name}: ${tokens}'
	}
	for op in ['+', '-', '*', '/', '%', '=', '==', '!=', '<', '<=', '>', '>=', '!', '&&', '||'] {
		tokens := alt_tokens(op)
		assert tokens[0].operator, op
		assert tokens[0].text(op) == op
	}
}

fn test_alt_call_cc_boundaries_preserve_division_and_source_spans() {
	for separator in [' ', '\u2000', '\u3000', '#| comment |#', '#;42 ', '#!fold-case '] {
		source := 'CaLl/Cc' + separator + '(x)'
		mut scanner := new_alt_scanner(source) or { panic(err) }
		name := scanner.next() or { panic(err) }
		assert name.span.kind == .identifier && !name.operator
		assert name.text(source) == 'CaLl/Cc', source
		assert name.span.start == 0 && name.span.end == 7
	}
	for source in ['call/ccx', 'call/ccλ', 'other/cc'] {
		tokens := alt_tokens(source)
		assert tokens.len == 4 && tokens[1].operator && tokens[1].text(source) == '/', source
	}
}

fn test_alt_scanner_retains_numeric_grammar_and_splits_real_division() {
	for number in ['0', '123', '-12', '+12', '.5', '-.5', '#xdead', '#E#XAB', '#e3/4', '1e-2',
		'1s+2', '1+2i', '-1-2i', '+i', '-i', '2@3', '1/2+3/4i'] {
		tokens := alt_tokens(number)
		assert tokens.len == 2, '${number}: ${tokens}'
		assert tokens[0].span.kind == .number, number
		assert tokens[0].text(number) == number
	}
	for source, expected in {
		'1+2':    ['1', '+', '2']
		'1-2':    ['1', '-', '2']
		'8/4/2':  ['8', '/', '4', '/', '2']
		'1e-2+3': ['1e-2', '+', '3']
		'2*-3':   ['2', '*', '-3']
		'2--3':   ['2', '-', '-3']
	} {
		tokens := alt_tokens(source)
		assert tokens.len == expected.len + 1, source
		for i, spelling in expected {
			assert tokens[i].text(source) == spelling, source
		}
	}
}

fn test_alt_scanner_strings_characters_comments_and_original_byte_positions() {
	source := '; f(ignored,[])\r\n  f("λ,[x]\\\"", #\\,, #\\], #\\λ)'
	tokens := alt_tokens(source)
	assert tokens[0].span.line == 2 && tokens[0].span.column == 3
	assert tokens[2].span.kind == .string_literal
	assert tokens[2].text(source) == '"λ,[x]\\\""'
	for i in [4, 6, 8] {
		assert tokens[i].span.kind == .character
	}
	assert tokens[4].text(source) == r'#\,'
	assert tokens[6].text(source) == r'#\]'
	assert tokens[8].text(source) == r'#\λ'
	assert tokens.last().span.column == source.len - 17 + 1
	for character in [r'#\(', r'#\)', r'#\[', r'#\]', r'#\,', r'#\+', r'#\space', r'#\newline',
		r'#\😀'] {
		tokens2 := alt_tokens('f(' + character + ',x)')
		assert tokens2[2].span.kind == .character, character
		assert tokens2[2].text('f(' + character + ',x)') == character
	}
}

fn test_alt_scanner_rejects_invalid_utf8_atoms_and_characters_with_locations() {
	if _ := new_alt_scanner('\xff') {
		assert false
	}
	for invalid in ['12abc', '#xg', '\x00', '&', '|', r'#\bad', r'#\'] {
		source := 'ok\n  ' + invalid
		mut scanner := new_alt_scanner(source) or { panic(err) }
		scanner.next() or { panic(err) }
		if token := scanner.next() {
			assert false, '${invalid}: ${token}'
		} else {
			assert err is LexError
			if err is LexError {
				assert err.offset == 5 && err.line == 2 && err.column == 3, '${invalid}: ${err}'
			}
		}
	}
}

fn test_alt_scanner_braces_restore_call_context_and_preserve_literals() {
	source := 'f({1\n-2\n+i},3-4)'
	expected := ['f', '(', '{', '1', '-2', '+i', '}', ',', '3', '-', '4', ')', '']
	tokens := alt_tokens(source)
	assert tokens.len == expected.len
	for i, token in tokens {
		assert token.text(source) == expected[i], '${i}: ${token}'
	}
	assert tokens[2].brace && tokens[6].brace
	for i in [3, 4, 5] {
		assert tokens[i].span.kind == .number
	}
	assert tokens[9].operator
	with_literals := alt_tokens('f("{x}", #\\{, #\\}, {1 ; ignored }\n2})')
	assert with_literals.filter(it.brace).len == 2
	assert with_literals.filter(it.span.kind == .character).len == 2
}

fn test_alt_scanner_long_operator_stream_and_complex_numeric_prefixes() {
	tokens := alt_tokens('1+'.repeat(20000) + '1')
	assert tokens.len == 40002
	for number in ['#e#xA+BI', '#i-3/4', '#b10', '2@3', '-2i'] {
		for suffix in ['', ',x', '*2', '+3'] {
			source := number + suffix
			first := alt_tokens(source)[0]
			assert first.span.kind == .number, source
			assert first.text(source) == number, source
		}
	}
}

fn test_alt_scanner_signed_numbers_at_new_top_level_lines_and_nested_subtraction() {
	source := '1\n-3\n+i\nf(1\n-2)'
	tokens := alt_tokens(source)
	for i in [0, 1, 2] {
		assert tokens[i].span.kind == .number
	}
	assert tokens[1].text(source) == '-3'
	assert tokens[2].text(source) == '+i'
	assert tokens[6].operator && tokens[6].text(source) == '-'
}
