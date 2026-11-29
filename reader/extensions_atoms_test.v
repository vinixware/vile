module reader

import arena
import lexer

fn test_decoded_names_share_unicode17_full_folding_and_preserve_case_directives() {
	doc := read_all('Straße K Σςσ İ #!no-fold-case Straße #!fold-case FOO') or { panic(err.msg()) }
	assert doc.forms.len == 6
	for i, expected in ['strasse', 'k', 'σσσ', 'i\xCC\x87', 'Straße', 'foo'] {
		assert doc.arena.symbol_name(doc.forms[i]) or { panic(err.msg()) } == expected
	}
	assert doc.final_fold_case()
	no := read_all('FOO', fold_case: false) or { panic(err.msg()) }
	assert no.arena.symbol_name(no.forms[0]) or { panic(err.msg()) } == 'FOO'
	assert !no.final_fold_case()
	assert sizeof(Cell) == 32
}

fn test_escaped_identifiers_accept_any_scalar_and_match_decoded_names() {
	doc := read_all(r'|A B| |\x0;FOO| \x31;name a\x20;b || |Straße|') or { panic(err.msg()) }
	for i, expected in ['a b', '\x00foo', '1name', 'a b', '', 'strasse'] {
		assert doc.arena.symbol_name(doc.forms[i]) or { panic(err.msg()) } == expected
		if expected.is_ascii() {
			assert doc.arena.symbol_matches(doc.forms[i], expected) or { panic(err.msg()) }
		}
	}
}

fn test_all_string_escape_families_and_line_continuations_decode_once() {
	source := r'"\a\b\t\n\v\f\r\|\"\\\x1F600;\x0;"'
	doc := read_all(source) or { panic(err.msg()) }
	assert doc.arena.string_value(doc.forms[0]) or { panic(err.msg()) } == '\a\b\t\n\v\f\r|"\\😀\x00'
	for ending in ['\n', '\r', '\r\n', '\xC2\x85', '\r\xC2\x85', '\xE2\x80\xA8'] {
		d := read_all('"left\\ \t' + ending + ' \tright" "left' + ending + 'right"') or { panic(err.msg()) }
		assert d.arena.string_value(d.forms[0]) or { panic(err.msg()) } == 'leftright'
		assert d.arena.string_value(d.forms[1]) or { panic(err.msg()) } == 'left\nright'
	}
}

fn test_named_characters_and_hex_preserve_exact_single_character_case() {
	for item in [r'#\null', r'#\nul', r'#\alarm', r'#\backspace', r'#\tab', r'#\linefeed', r'#\newline',
		r'#\vtab', r'#\page', r'#\return', r'#\escape', r'#\esc', r'#\space', r'#\delete', r'#\x1F600',
		r'#\A'] {
		d := read_all(item) or { panic(err.msg()) }
		ch := d.arena.character_value(d.forms[0]) or { panic(err.msg()) }
		assert ch >= 0
		if item == r'#\A' {
			assert ch == `A`
		}
		if item == r'#\x1F600' {
			assert ch == `😀`
		}
	}
	d := read_all(r'#!no-fold-case #\space #\A') or { panic(err.msg()) }
	assert d.arena.character_value(d.forms[1]) or { panic(err.msg()) } == `A`
	if _ := read_all(r'#!no-fold-case #\SPACE') {
		assert false
	} else {
		assert err.msg().contains('invalid character')
	}
}

fn test_prepared_symbol_ascii_matching_and_unicode_folding_allocate_no_operation_storage() {
	mut region := arena.new(chunk_size: 8192)
	region.push()
	defer {
		region.pop()
		region.free()
	}
	doc := read_all(r'DeFiNe \x64;efine |DEFINE| K Straße') or { panic(err.msg()) }
	before := region.used()
	for _ in 0 .. 1000 {
		for i in 0 .. 3 {
			assert doc.arena.symbol_matches(doc.forms[i], 'define') or { panic(err.msg()) }
		}
		assert doc.arena.symbol_matches(doc.forms[3], 'k') or { panic(err.msg()) }
		assert doc.arena.symbol_matches(doc.forms[4], 'strasse') or { panic(err.msg()) }
	}
	assert region.used() == before
}

fn test_raw_character_consumes_one_scalar_with_crlf_and_crnel_counted_once() {
	for tail in ['\n', '\xC2\x85'] {
		source := r'#\' + '\r' + tail + 'x'
		for alt in [false, true] {
			d := if alt {
				read_alt(source) or { panic(err.msg()) }
			} else {
				read_all(source) or { panic(err.msg()) }
			}
			assert d.forms.len == 2
			assert d.arena.raw_text(d.forms[0]) or { panic(err.msg()) } == r'#\' + '\r'
			assert d.arena.character_value(d.forms[0]) or { panic(err.msg()) } == `\r`
			n := d.arena.node(d.forms[1]) or { panic(err.msg()) }
			assert n.line == 2 && n.column == 1
		}
	}
	for raw in ['\r', '\n', '\xC2\x85', '\xE2\x80\xA8'] {
		d := read_all(r'#\' + raw + ' x') or { panic(err.msg()) }
		assert d.arena.character_value(d.forms[0]) or { panic(err.msg()) } == raw.runes()[0]
		n := d.arena.node(d.forms[1]) or { panic(err.msg()) }
		assert n.line == 2 && n.column == 2
	}
}

fn test_inline_hex_prefix_and_digits_ignore_case_in_every_atom_context() {
	for alt in [false, true] {
		for mode in ['', '#!no-fold-case '] {
			for name in [r'|\X41;|', r'\X41;BC'] {
				d := if alt {
					read_alt(mode + name) or { panic(err.msg()) }
				} else {
					read_all(mode + name) or { panic(err.msg()) }
				}
				expected := if name.starts_with('|') {
					if mode == '' { 'a' } else { 'A' }
				} else {
					if mode == '' { 'abc' } else { 'ABC' }
				}
				assert d.arena.symbol_name(atom_statement_operand(d, d.forms[0], alt)) or { panic(err.msg()) } == expected
			}
			c := if alt {
				read_alt(mode + r'#\X1f600') or { panic(err.msg()) }
			} else {
				read_all(mode + r'#\X1f600') or { panic(err.msg()) }
			}
			assert c.arena.character_value(c.forms[0]) or { panic(err.msg()) } == `😀`
			literal := if alt {
				read_alt(mode + r'#\X') or { panic(err.msg()) }
			} else {
				read_all(mode + r'#\X') or { panic(err.msg()) }
			}
			assert literal.arena.character_value(literal.forms[0]) or { panic(err.msg()) } == `X`
			text := if alt {
				read_alt(mode + r'"\X41;\X0;\X1f600;"') or { panic(err.msg()) }
			} else {
				read_all(mode + r'"\X41;\X0;\X1f600;"') or { panic(err.msg()) }
			}
			assert text.arena.string_value(text.forms[0]) or { panic(err.msg()) } == 'A\x00😀'
		}
	}
	for source in [r'\X;', r'|\X110000;|', r'"\XD800;"'] {
		if _ := read_all(source) {
			assert false, source
		} else {
			assert err is lexer.LexError
		}
	}
}

fn test_consolidated_case_rules_keep_directives_names_literals_and_mnemonics_distinct() {
	for alt in [false, true] {
		source := r'#!NO-FOLD-CASE Foo |BAR| #\space #\A #\X41 "MiXeD" #!R6RS Baz #!fOlD-cAsE FOO |BAR| #\SPACE #\ſpace #\A #\X41 "MiXeD"'
		d := if alt {
			read_alt(source) or { panic(err.msg()) }
		} else {
			read_all(source) or { panic(err.msg()) }
		}
		assert d.forms.len == 14
		for index, want in {
			0: 'Foo'
			1: 'BAR'
			6: 'Baz'
			7: 'foo'
			8: 'bar'
		} {
			assert d.arena.symbol_name(atom_statement_operand(d, d.forms[index], alt)) or { panic(err.msg()) } == want
		}
		for index, want in {
			2:  ` `
			3:  `A`
			4:  `A`
			9:  ` `
			10: ` `
			11: `A`
			12: `A`
		} {
			assert d.arena.character_value(d.forms[index]) or { panic(err.msg()) } == want
		}
		for index in [5, 13] {
			assert d.arena.string_value(d.forms[index]) or { panic(err.msg()) } == 'MiXeD'
		}
		assert d.final_fold_case()
		for directive in ['#!NO-FOLD-CASE', '#!No-FoLd-CaSe'] {
			for name in [r'#\SPACE', r'#\ſpace'] {
				if _ := extension_read_mode(directive + ' ' + name, alt) {
					assert false, name
				} else {
					assert err is lexer.LexError
				}
			}
		}
		for directive in ['#!FOLD-CASE', '#!NO-FOLD-CASE'] {
			for spelling in [r'"\N"', r'|\N|', r'"\A"', r'|\T|'] {
				if _ := extension_read_mode(directive + ' ' + spelling, alt) {
					assert false, spelling
				} else {
					assert err is lexer.LexError
				}
			}
		}
	}
}

fn extension_read_mode(source string, alt bool) !Document {
	if alt { return read_alt(source) }
	return read_all(source)
}

// The Vile reader now wraps standalone names; inspect the original identifier
// while also checking that the wrapper has exactly its one expected operand.
fn atom_statement_operand(doc &Document, id NodeId, alt bool) NodeId {
	if !alt { return id }
	root := doc.arena.node(id) or { panic(err.msg()) }
	assert root.kind == .pair
	head := doc.arena.node(root.car) or { panic(err.msg()) }
	assert head.abbreviation == .alt_statement
	tail := doc.arena.node(root.cdr) or { panic(err.msg()) }
	assert tail.kind == .pair && tail.cdr == nil_node
	return tail.car
}
