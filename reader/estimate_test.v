module reader

fn sampling_syntax_error(source string) ReadError {
	if _ := read_all(source) {
		panic('expected a syntax error')
	} else {
		if err is ReadError { return err }
		panic('expected reader syntax error, got ${err}')
	}
}

fn test_large_scalar_and_empty_sources_do_not_reserve_compound_sized_arenas() {
	for source in ['a'.repeat(100000), '"' + 'x'.repeat(100000) + '"', ' '.repeat(100000)] {
		doc := read_all(source) or { panic(err) }
		assert doc.arena.storage_bytes() <= 256
		if doc.forms.len != 0 {
			assert doc.arena.raw_text(doc.forms[0]) or { panic(err) } == source
		}
	}
}

fn test_capacity_sampling_never_truncates_strings_or_utf8() {
	text := 'λ😀x'.repeat(4000)
	for padding in 0 .. 8 {
		source := '(' + ' '.repeat(padding) + '"' + text + '")'
		doc := read_all(source) or { panic(err) }
		root := doc.arena.node(doc.forms[0]) or { panic(err) }
		assert doc.arena.string_value(root.car) or { panic(err) } == text
		assert doc.arena.raw_text(doc.forms[0]) or { panic(err) } == source
		assert doc.arena.write(doc.forms[0]) or { panic(err) } == '("' + text + '")'
	}
}

fn test_capacity_sampling_does_not_replace_earlier_syntax_errors() {
	for prefix in [')', '(a . b c)', "')"] {
		short_error := sampling_syntax_error(prefix)
		long_error := sampling_syntax_error(prefix + ' '.repeat(10000) + '#bad')
		assert long_error.offset == short_error.offset
		assert long_error.line == short_error.line
		assert long_error.column == short_error.column
		assert long_error.message == short_error.message
		assert long_error.incomplete == short_error.incomplete
	}
}
