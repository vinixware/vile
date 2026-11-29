module reader

import strconv
import strings

fn test_official_unicode17_full_fold_mappings_through_both_readers() {
	fixture := $embed_file('testdata/unicode17-full-fold.tsv').to_string()
	mut source := strings.new_builder(fixture.len)
	mut expected := []string{}
	for line in fixture.split_into_lines() {
		fields := line.split('\t')
		source.write_string(r'|\x' + fields[0] + ';|\n')
		mut text := strings.new_builder(12)
		for hex in fields[1].split(' ') {
			cp := strconv.parse_uint(hex, 16, 32) or { panic(err.msg()) }
			text.write_string(rune(cp).str())
		}
		expected << text.str()
	}
	assert expected.len == 1585
	program := source.str()
	for alt in [false, true] {
		d := if alt {
			read_alt(program) or { panic(err.msg()) }
		} else {
			read_all(program) or { panic(err.msg()) }
		}
		assert d.forms.len == expected.len
		for i, want in expected {
			assert d.arena.symbol_name(golden_statement_operand(d, d.forms[i], alt)) or { panic(err.msg()) } == want, 'mapping ${i}'
		}
	}
}

// The Vile reader now wraps standalone names; inspect the original identifier
// while also checking that the wrapper has exactly its one expected operand.
fn golden_statement_operand(doc &Document, id NodeId, alt bool) NodeId {
	if !alt { return id }
	root := doc.arena.node(id) or { panic(err.msg()) }
	assert root.kind == .pair
	head := doc.arena.node(root.car) or { panic(err.msg()) }
	assert head.abbreviation == .alt_statement
	tail := doc.arena.node(root.cdr) or { panic(err.msg()) }
	assert tail.kind == .pair && tail.cdr == nil_node
	return tail.car
}
