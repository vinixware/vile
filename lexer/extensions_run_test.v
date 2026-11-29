module lexer

// Independent scalar oracle: source is valid UTF8 and semantic codepoints,
// rather than the native kernel's byte masks, choose each stopping position.
fn expected_unicode_run(source string, start int, string_mode bool) int {
	mut at := start
	view := unsafe { (&char(source.str + start)).vstring_literal_with_len(source.len - start) }
	for cp in view.runes() {
		if cp in [`\r`, `\n`, rune(0x85), rune(0x2028)] || (string_mode && cp in [`"`, `\\`]) || (!string_mode && cp == 0x2029) {
			return at
		}
		at += cp.str().len
	}
	return source.len
}

fn test_unicode_run_kernels_skip_ordinary_unicode_and_keep_every_line_boundary() {
	prefixes := ['λ😀x', '¢€\u2000', '\u2029λ', 'ASCII']
	for padding in 0 .. 32 {
		for prefix in prefixes {
			for ending in ['', '"', '\\', '\n', '\r', '\r\n', '\xC2\x85', '\r\xC2\x85', '\u2028',
				'\u2029'] {
				for tail in 0 .. 18 {
					source := 'a'.repeat(padding) + prefix.repeat(5) + ending + 'b'.repeat(tail)
					for start in [0, padding] {
						assert string_run_end_unicode(source, start) == expected_unicode_run(source, start, true), '${padding}/${tail}: ${source.bytes()}'
						assert comment_end_unicode(source, start) == expected_unicode_run(source, start, false)
					}
				}
			}
		}
	}
}

fn test_fast_atmosphere_and_string_paths_keep_raw_columns_after_unicode_runs() {
	for prefix in ['λ😀x', '¢€\u2000', '\u2029λ'] {
		for ending in ['\n', '\r', '\r\n', '\xC2\x85', '\r\xC2\x85', '\u2028'] {
			for padding in [0, 1, 14, 15, 16, 17, 31] {
				source := '"' + 'a'.repeat(padding) + prefix + ending + 'z" kept'
				mut s := new_scanner(source) or { panic(err.msg()) }
				assert s.next() or { panic(err.msg()) }.kind == .string_literal
				t := s.next() or { panic(err.msg()) }
				assert t.line == 2 && t.column == 4
				assert t.text(source) == 'kept'
			}
		}
	}
	mut s := new_scanner(';λ😀\u2029 x') or { panic(err.msg()) }
	t := s.next() or { panic(err.msg()) }
	assert t.text(';λ😀\u2029 x') == 'x'
	assert t.line == 1 && t.column == 12
}

// A pending-escape state machine is independent of the native block masks.
// It returns the slash that starts an extended/incomplete escape, or the first
// unescaped quote/line ending, and never treats an escaped quote as a stop.
fn expected_legacy_run(source string, start int) int {
	mut pending := false
	for at in start .. source.len {
		c := source[at]
		if pending {
			if c !in [`"`, `\\`] { return at - 1 }
			pending = false
		} else if c == `\\` {
			pending = true
		} else if c in [`"`, `\r`, `\n`] {
			return at
		}
	}
	return if pending { source.len - 1 } else { source.len }
}

fn test_legacy_escape_run_all_slash_parities_lanes_tails_and_cold_transitions() {
	for padding in 0 .. 32 {
		for slashes in 0 .. 12 {
			for ending in ['', '"', '\\', '\\q', '\\x', '\\x1;', '\r', '\n'] {
				for tail in 0 .. 18 {
					source := 'a'.repeat(padding) + '\\'.repeat(slashes) + ending + 'z'.repeat(tail)
					for start in [0, padding] {
						assert string_legacy_run_end(source, start) == expected_legacy_run(source, start), '${padding}/${slashes}/${tail}: ${source.bytes()}'
					}
				}
			}
		}
		for unit in [r'a\\b\"', r'\\\"x', r'\"', r'\\'] {
			for ending in ['"', '\\q', '\\x', '\r', '\n', '\\'] {
				source := 'a'.repeat(padding) + unit.repeat(17) + ending
				assert string_legacy_run_end(source, 0) == expected_legacy_run(source, 0)
			}
		}
	}
}

fn test_fused_legacy_strings_keep_spans_columns_and_exact_malformed_offsets() {
	for padding in 0 .. 32 {
		prefix := 'a'.repeat(padding) + r'\\\"x'.repeat(19)
		source := '"' + prefix + '" kept'
		mut scanner := new_scanner(source) or { panic(err.msg()) }
		t := scanner.next() or { panic(err.msg()) }
		assert t.start == 0 && t.end == prefix.len + 2
		assert scanner.token_flags() == 0
		next := scanner.next() or { panic(err.msg()) }
		assert next.start == prefix.len + 3 && next.column == prefix.len + 4
		for suffix in [r'\q"', r'\x"', r'\xg;"', r'\x110000;"', r'\x1'] {
			bad := '"' + prefix + suffix
			mut failed := new_scanner(bad) or { panic(err.msg()) }
			if _ := failed.next() {
				assert false, bad
			} else {
				assert err is LexError
				if err is LexError {
					assert err.offset == prefix.len + 1
					assert err.line == 1 && err.column == prefix.len + 2
					assert err.incomplete == (suffix == r'\x1')
				}
			}
		}
		for slashes in [1, 3, 5] {
			bad := '"' + prefix + '\\'.repeat(slashes)
			mut failed := new_scanner(bad) or { panic(err.msg()) }
			if _ := failed.next() {
				assert false
			} else {
				assert err is LexError
				if err is LexError {
					assert err.offset == 0 && err.incomplete
				}
			}
			assert failed.source_state().consumed == bad.len
		}
	}
}
