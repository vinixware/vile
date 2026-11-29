module lexer

fn test_scanner_returns_one_span_at_a_time() {
	source := '(+ 12 3)'
	mut scanner := new_scanner(source) or { panic(err) }
	assert scanner.next() or { panic(err) } == TokenSpan{.lparen, 0, 1, 1, 1}
	assert scanner.next() or { panic(err) } == TokenSpan{.identifier, 1, 2, 1, 2}
	assert scanner.next() or { panic(err) } == TokenSpan{.number, 3, 5, 1, 4}
	assert scanner.next() or { panic(err) } == TokenSpan{.number, 6, 7, 1, 7}
	assert scanner.next() or { panic(err) } == TokenSpan{.rparen, 7, 8, 1, 8}
	assert scanner.next() or { panic(err) } == TokenSpan{.eof, 8, 8, 1, 9}
}

fn test_scanner_eof_is_stable() {
	mut scanner := new_scanner('; comment\r\n') or { panic(err) }
	expected := TokenSpan{.eof, 11, 11, 2, 1}
	for _ in 0 .. 10 {
		assert scanner.next() or { panic(err) } == expected
	}
}

fn test_empty_scanner() {
	mut scanner := new_scanner('') or { panic(err) }
	assert scanner.next() or { panic(err) } == TokenSpan{.eof, 0, 0, 1, 1}
}

fn test_interleaved_scanners_have_independent_cursors() {
	mut first := new_scanner('a 12') or { panic(err) }
	mut second := new_scanner('\n#t') or { panic(err) }
	assert first.next() or { panic(err) } == TokenSpan{.identifier, 0, 1, 1, 1}
	assert second.next() or { panic(err) } == TokenSpan{.boolean, 1, 3, 2, 1}
	assert first.next() or { panic(err) } == TokenSpan{.number, 2, 4, 1, 3}
	assert second.next() or { panic(err) } == TokenSpan{.eof, 3, 3, 2, 3}
}

fn test_span_values_remain_valid_after_advancing() {
	source := 'first second third'
	mut scanner := new_scanner(source) or { panic(err) }
	first := scanner.next() or { panic(err) }
	scanner.next() or { panic(err) }
	scanner.next() or { panic(err) }
	assert first == TokenSpan{.identifier, 0, 5, 1, 1}
	assert first.text(source) == 'first'
}

fn test_streaming_error_keeps_its_source_location() {
	mut scanner := new_scanner('ok\n  #bad') or { panic(err) }
	assert scanner.next() or { panic(err) } == TokenSpan{.identifier, 0, 2, 1, 1}
	if _ := scanner.next() {
		assert false, 'expected an error after the valid prefix'
	} else {
		assert err is LexError
		if err is LexError {
			assert err.offset == 5
			assert err.line == 2
			assert err.column == 3
		}
	}
}

fn test_scanner_validates_utf8_at_construction() {
	if _ := new_scanner([u8(0xff)].bytestr()) {
		assert false, 'invalid UTF-8 must fail before scanning'
	} else {
		assert err is LexError
	}
}

fn test_number_recognition_stays_inside_its_span() {
	for number in ['12', '-12', '1/2', '.5', '#xAB', '#E#X-AB+CDI', '#i1e-3', '+I', '-3/4i',
		'1e-2+3e+4i', '1#@-2#'] {
		source := 'before (${number}) after'
		mut scanner := new_scanner(source) or { panic(err) }
		scanner.next() or { panic(err) }
		scanner.next() or { panic(err) }
		span := scanner.next() or { panic(err) }
		assert span.kind == .number, number
		assert span.start == 8
		assert span.end == 8 + number.len
		assert span.text(source) == number
		assert scanner.next() or { panic(err) } == TokenSpan{.rparen, 8 + number.len, 9 + number.len, 1, 9 + number.len}
	}
}

fn test_span_text_preserves_spelling_for_every_category() {
	for text in ['(', ')', '#(', "'", '`', ',', ',@', '.', 'AbC', '#t', '#T', '#f', '#F', '#E#XAB',
		r'#\NewLine', r'"a\"b"'] {
		mut scanner := new_scanner(text) or { panic(err) }
		span := scanner.next() or { panic(err) }
		assert span.text(text) == text
		assert scanner.next() or { panic(err) } == TokenSpan{.eof, text.len, text.len, 1, text.len + 1}
	}
}

fn test_scanner_handles_many_tokens_without_collecting_them() {
	source := '(+ 12 3)\n'.repeat(50000)
	mut scanner := new_scanner(source) or { panic(err) }
	mut count := 0
	for {
		span := scanner.next() or { panic(err) }
		count++
		if span.kind == .eof {
			assert span.start == source.len
			assert span.line == 50001
			assert span.column == 1
			break
		}
	}
	assert count == 250001
}
