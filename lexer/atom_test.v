module lexer

fn assert_atom_kind(source string, kind TokenKind) {
	mut scanner := new_scanner(source) or { panic(err) }
	assert scanner.next() or { panic(err) } == TokenSpan{kind, 0, source.len, 1, 1}
	assert scanner.next() or { panic(err) } == TokenSpan{.eof, source.len, source.len, 1, source.len + 1}
}

fn test_subsequent_byte_membership_matches_r5rs_ascii_alphabet() {
	alphabet := 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!\$%&*/:<=>?^_~+-.@'
	for byte in 0 .. 256 {
		assert is_subsequent(u8(byte)) == (byte < 128 && alphabet.contains(u8(byte).ascii_str())), 'byte ${byte}'
	}
}

fn test_fused_identifier_scan_covers_every_ascii_byte_after_every_initial() {
	// Explicit grammar alphabets keep this oracle independent of the scanner's
	// byte predicates and its fused-loop stopping condition.
	initials := 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ@!\$%&*/:<=>?^_~'
	subsequent := initials + '0123456789+-.@'
	delimiters := ' \t\n\r\v\f();"|'
	for first in initials {
		for byte in 0 .. 128 {
			c := u8(byte).ascii_str()
			atom := first.ascii_str() + c + 'tail'
			mut scanner := new_scanner(atom) or { panic(err) }
			if delimiters.contains(c) {
				span := scanner.next() or { panic(err) }
				assert span == TokenSpan{.identifier, 0, 1, 1, 1}, '${atom.bytes()}'
			} else if subsequent.contains(c) {
				span := scanner.next() or { panic(err) }
				assert span == TokenSpan{.identifier, 0, atom.len, 1, 1}, '${atom.bytes()}'
				assert scanner.next() or { panic(err) } == TokenSpan{.eof, atom.len, atom.len, 1, atom.len + 1}
			} else {
				if span := scanner.next() {
					assert false, 'expected an error for ${atom.bytes()}, got ${span}'
				} else {
					assert err is LexError
					if err is LexError {
						assert err.offset == if byte == 92 { 1 } else { 0 }
						assert err.line == 1
						assert err.column == if byte == 92 { 2 } else { 1 }
						assert if byte == 92 {
							err.message.contains('escape')
						} else {
							err.message.contains(atom)
						}
					}
				}
			}
		}
	}
}

fn test_invalid_identifier_suffix_keeps_full_atom_and_opening_position() {
	for length in [1, 2, 15, 16, 17, 31, 32, 33, 127, 128, 129, 4096] {
		for bad in ['#', '\\', '[', ']', '{', '}', "'", '`', ',', '\x00'] {
			atom := 'a'.repeat(length) + bad + 'more-tail+123'
			for ending in ['', ' ', '\r\n', '; comment', ')', '""'] {
				source := 'ok\r\n  ' + atom + ending
				mut scanner := new_scanner(source) or { panic(err) }
				assert scanner.next() or { panic(err) } == TokenSpan{.identifier, 0, 2, 1, 1}
				if span := scanner.next() {
					assert false, 'expected an error for ${atom.bytes()}, got ${span}'
				} else {
					assert err is LexError
					if err is LexError {
						assert err.offset == if bad == '\\' { 6 + length } else { 6 }
						assert err.line == 2
						assert err.column == if bad == '\\' { 3 + length } else { 3 }
						assert if bad == '\\' {
							err.message.contains('escape')
						} else {
							err.message.contains(atom)
						}
					}
				}
			}
		}
	}
}

fn test_fused_identifier_scan_preserves_peculiar_identifiers_and_numbers() {
	for identifier in ['+', '-', '...', 'i', 'i+2', 'inf.0', 'nan.0', 'a123', 'A.B@C+-9', 'list->vector',
		'call/cc', '<=', '=', '..', '....', '+foo', '-foo', '.foo', 'λ', '😀', '+-2i', '+i@2'] {
		assert_atom_kind(identifier, .identifier)
	}
	assert_atom_kind('.', .dot)
	for number in ['0', '123', '-12', '+12', '.5', '-.5', '1/2', '#xdead', '#e#xA+BI', '1e2', '+i',
		'-i', '2@3', '1-2i'] {
		assert_atom_kind(number, .number)
	}
	for invalid in ['1foo', '1e', '+1x', '#xg', '#eabc', 'i#t', 'name#f'] {
		mut scanner := new_scanner(invalid) or { panic(err) }
		if span := scanner.next() {
			assert false, 'expected an error for ${invalid}, got ${span}'
		} else {
			assert err is LexError
		}
	}
}

fn test_fused_identifier_scan_stops_at_each_delimiter_after_long_names() {
	name := 'A9!\$%&*/:<=>?^_~+-.@'.repeat(256)
	for delimiter in [' ', '\t', '\n', '\r', '\r\n', '\v', '\f', '(', ')', '""', '; comment'] {
		mut scanner := new_scanner('  ' + name + delimiter) or { panic(err) }
		span := scanner.next() or { panic(err) }
		assert span == TokenSpan{.identifier, 2, 2 + name.len, 1, 3}
	}
}

fn test_identifier_blocks_preserve_all_ascii_stops_and_punctuation() {
	subsequent := 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!\$%&*/:<=>?^_~+-.@'
	delimiters := ' \t\n\r\v\f();"|'
	for padding in [0, 7, 15] {
		for lane in 0 .. 16 {
			for byte in 0 .. 128 {
				c := u8(byte).ascii_str()
				prefix := 'A' + 'a'.repeat(16 + lane)
				atom := prefix + c + 'Z9'.repeat(32)
				source := ' '.repeat(padding) + atom
				mut scanner := new_scanner(source) or { panic(err) }
				if subsequent.contains(c) {
					assert scanner.next() or { panic(err) } == TokenSpan{.identifier, padding, source.len, 1, padding + 1}
				} else if delimiters.contains(c) {
					assert scanner.next() or { panic(err) } == TokenSpan{.identifier, padding, padding + prefix.len, 1, padding + 1}
				} else {
					if token := scanner.next() {
						assert false, 'expected error at lane ${lane}, byte ${byte}, got ${token}'
					} else {
						assert err is LexError
						if err is LexError {
							assert err.offset == if byte == 92 {
								padding + prefix.len
							} else {
								padding
							}
							assert err.line == 1
							assert err.column == if byte == 92 {
								padding + prefix.len + 1
							} else {
								padding + 1
							}
							assert if byte == 92 {
								err.message.contains('escape')
							} else {
								err.message == 'invalid token `${atom}`'
							}
						}
					}
				}
			}
		}
	}
}

fn test_fused_integer_scan_handles_leading_zeros_long_runs_and_numeric_suffixes() {
	for integer in ['0', '000123', '0123456789'.repeat(4096)] {
		assert_atom_kind(integer, .number)
		for delimiter in [' ', '\t', '\n', '\r', '\r\n', '\v', '\f', '(', ')', '""', '; comment'] {
			mut scanner := new_scanner('\n  ' + integer + delimiter) or { panic(err) }
			assert scanner.next() or { panic(err) } == TokenSpan{.number, 3, 3 + integer.len, 2, 3}
		}
	}
	for number in ['123/456', '123.456', '123e-4', '123##', '123+4i', '123-4i', '123@4', '123+i',
		'123-i', '123.##e4'] {
		assert_atom_kind(number, .number)
	}
	for suffix in ['foo', 'e', '/', '+', '#z', '@', 'λ', "'x"] {
		atom := '0123456789'.repeat(32) + suffix
		mut scanner := new_scanner('ok\n  ' + atom + ' next') or { panic(err) }
		assert scanner.next() or { panic(err) } == TokenSpan{.identifier, 0, 2, 1, 1}
		if span := scanner.next() {
			assert false, 'expected an error for ${atom}, got ${span}'
		} else {
			assert err is LexError
			if err is LexError {
				assert err.offset == 5
				assert err.line == 2
				assert err.column == 3
				assert err.message.contains(atom)
			}
		}
	}
}

fn test_signed_integer_fast_path_preserves_spans_and_all_delimiters() {
	for sign in ['+', '-'] {
		for digits in ['0', '000123', '0123456789'.repeat(4096)] {
			integer := sign + digits
			assert_atom_kind(integer, .number)
			for delimiter in [' ', '\t', '\n', '\r', '\r\n', '\v', '\f', '(', ')', '""', '; comment'] {
				mut scanner := new_scanner('\n  ' + integer + delimiter) or { panic(err) }
				assert scanner.next() or { panic(err) } == TokenSpan{.number, 3, 3 + integer.len, 2, 3}
			}
		}
		for suffix in ['i', '/4', '.5', 'e-3', '##', '+4i', '-4i', '@-4', '+i', '-i'] {
			assert_atom_kind(sign + '123' + suffix, .number)
		}
		for suffix in ['foo', 'e', '/', '+', '#z', '@', 'λ', "'x"] {
			atom := sign + '123' + suffix
			mut scanner := new_scanner('ok\n  ' + atom + ' next') or { panic(err) }
			scanner.next() or { panic(err) }
			if span := scanner.next() {
				assert false, 'expected an error for ${atom}, got ${span}'
			} else {
				assert err is LexError
				if err is LexError {
					assert err.offset == 5 && err.line == 2 && err.column == 3
					assert err.message.contains(atom)
				}
			}
		}
	}
}
