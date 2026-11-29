module main

import lexer

fn test_public_scanner_api() {
	source := '12'
	mut scanner := lexer.new_scanner(source) or { panic(err) }
	span := scanner.next() or { panic(err) }
	assert span.kind == .number
	assert span.start == 0
	assert span.end == 2
	assert span.text(source) == '12'
	assert scanner.next() or { panic(err) } == lexer.TokenSpan{.eof, 2, 2, 1, 3}
}

fn test_public_tokenizer_api() {
	tokens := lexer.tokenize('(+ 12 3)') or { panic(err) }
	assert tokens[0].kind == .lparen
	assert tokens[1].kind == .identifier
	assert tokens[1].lexeme == '+'
	assert tokens[2].kind == .number
	assert tokens[2].lexeme == '12'
	assert tokens[2].start == 3
	assert tokens[2].end == 5
	assert tokens.last().kind == .eof
}

fn test_public_lexical_error_api() {
	if _ := lexer.tokenize('\n  #bad') {
		assert false, 'expected a lexical error'
	} else {
		assert err is lexer.LexError
		if err is lexer.LexError {
			assert err.offset == 3
			assert err.line == 2
			assert err.column == 3
		}
	}
}
