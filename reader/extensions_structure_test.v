module reader

import strings
import arena
import lexer

fn extension_list_items(doc &Document, root NodeId) []NodeId {
	mut out := []NodeId{}
	mut current := root
	for {
		n := doc.arena.node(current) or { panic(err.msg()) }
		if n.kind == .empty_list { return out }
		assert n.kind == .pair
		out << n.car
		current = n.cdr
	}
	return out
}

fn test_bytevectors_retain_numeric_spans_for_the_existing_runtime_parser() {
	for source in ['#u8(0 255 #x41 #e1.0 1/1)', '#vu8(0 255 #x41 #e1.0 1/1)'] {
		d := read_all(source) or { panic(err.msg()) }
		n := d.arena.node(d.forms[0]) or { panic(err.msg()) }
		assert n.kind == .bytevector
		assert d.arena.bytevector_length(d.forms[0]) or { panic(err.msg()) } == 5
		for i, expected in ['0', '255', '#x41', '#e1.0', '1/1'] {
			id := d.arena.bytevector_at(d.forms[0], i) or { panic(err.msg()) }
			assert d.arena.raw_text(id) or { panic(err.msg()) } == expected
		}
	}
	for source in ['#u8(a)', '#u8((1))', '#u8(1 . 2)', '#u8(#t)', '#u8(#1=())'] {
		if _ := read_all(source) {
			assert false, source
		} else {
			assert err is ReadError
		}
	}
	// Syntactic reader deliberately leaves numeric domains to runtime parsing.
	assert read_all('#u8(256 1/0 #i1)') != none
}

fn test_productive_pair_vector_cycles_and_alias_occurrence_locations() {
	for source in ['#1=(a . #1#)', '#1=(#1#)', '#1=#(#1#)'] {
		d := read_all(source) or { panic(err.msg()) }
		assert d.arena.has_labels()
		root := d.arena.canonical_id(d.forms[0]) or { panic(err.msg()) }
		n := d.arena.node(d.forms[0]) or { panic(err.msg()) }
		assert n.start == 0
		assert n.end == source.len
		ref := if n.kind == .vector {
			d.arena.vector_at(d.forms[0], 0) or { panic(err.msg()) }
		} else if source == '#1=(#1#)' {
			n.car
		} else {
			n.cdr
		}
		assert d.arena.canonical_id(ref) or { panic(err.msg()) } == root
		position := d.arena.node(ref) or { panic(err.msg()) }
		expected := source.last_index('#1#') or { panic('missing reference spelling') }
		assert position.start == expected
		assert position.end == position.start + 3
	}
	both := read_all('#1=(a) #1=(b)') or { panic(err.msg()) }
	assert both.forms.len == 2
	assert both.arena.canonical_id(both.forms[0]) or { panic(err.msg()) } != both.arena.canonical_id(both.forms[1]) or { panic(err.msg()) }
}

fn test_forward_references_share_string_and_bytevector_identity_by_canonical_id() {
	d := read_all('(#2# #1=#2# #2="same" #3=#u8(1 2) #3#)') or { panic(err.msg()) }
	items := extension_list_items(&d, d.forms[0])
	first := d.arena.canonical_id(items[0]) or { panic(err.msg()) }
	for i in 1 .. 3 {
		assert d.arena.canonical_id(items[i]) or { panic(err.msg()) } == first
	}
	assert d.arena.string_value(first) or { panic(err.msg()) } == 'same'
	assert d.arena.canonical_id(items[3]) or { panic(err.msg()) } == d.arena.canonical_id(items[4]) or { panic(err.msg()) }
	alias := read_all('(#00=7 #0#)') or { panic(err.msg()) }
	ids := extension_list_items(&alias, alias.forms[0])
	assert alias.arena.canonical_id(ids[0]) or { panic(err.msg()) } == alias.arena.canonical_id(ids[1]) or { panic(err.msg()) }
}

fn test_alias_only_cycles_duplicates_and_unresolved_names_fail_without_hanging() {
	for source in ['#1=#1#', '(#1=#2# #2=#1#)', '(#1#)', '#1=1 #1#', '(#0=1 #00=2)', '#1='] {
		if _ := read_all(source) {
			assert false, source
		} else {
			assert err is ReadError, source
			if err is ReadError {
				assert err.incomplete == (source == '#1=')
			}
		}
	}
}

fn test_long_forward_alias_chains_use_iterative_resolution() {
	mut source := strings.new_builder(65536)
	defer { unsafe { source.free() } }
	source.write_u8(`(`)
	for i in 0 .. 4095 { source.write_string('#${i}=#${i + 1}# ') }
	source.write_string('#4095=1 #0#)')
	d := read_all(source.str()) or { panic(err.msg()) }
	items := extension_list_items(&d, d.forms[0])
	assert items.len == 4097
	assert d.arena.canonical_id(items[0]) or { panic(err.msg()) } == d.arena.canonical_id(items.last()) or { panic(err.msg()) }
}

fn test_datum_comments_are_streamed_with_independent_label_scopes() {
	for source in ['#;(a b c) kept', '#;#;a b kept', '#;(#1# #1=(x)) kept', '#;#u8(1 2 3) kept'] {
		d := read_all(source) or { panic(err.msg()) }
		assert d.forms.len == 1
		assert d.arena.symbol_name(d.forms[0]) or { panic(err.msg()) } == 'kept'
		assert d.arena.len() == 2
		assert !d.arena.has_labels()
	}
	cycle := read_all('#1=(a #;#1=(ignored) . #1#)') or { panic(err.msg()) }
	assert cycle.arena.has_labels()
	for source in ['#;(#1#) kept', '#1=(a #;#1# . #1#)', '#;#1=() #1#', '#;', '#;#;a', '#;(a . b c)'] {
		if _ := read_all(source) {
			assert false, source
		} else {
			assert err is ReadError
		}
	}
	d := read_all('(a #;b) #;c #!no-fold-case KEPT') or { panic(err.msg()) }
	assert d.forms.len == 2
	assert d.arena.symbol_name(d.forms[1]) or { panic(err.msg()) } == 'KEPT'
	assert !d.final_fold_case()
}

fn test_huge_discarded_datum_does_not_grow_the_published_cell_arena() {
	d := read_all('#;(' + 'a '.repeat(250000) + ') kept') or { panic(err.msg()) }
	assert d.arena.len() == 2
	assert d.arena.storage_bytes() <= 4096
	assert d.arena.lines.len == 0
	assert d.arena.elements.len == 0
	assert d.arena.symbol_name(d.forms[0]) or { panic(err.msg()) } == 'kept'
}

fn test_label_table_header_and_buffers_have_one_explicit_scratch_owner() {
	mut caller := arena.new(chunk_size: 4096)
	caller.push()
	before := caller.used()
	mut table := new_label_table()
	assert table.storage.owns(table)
	token := lexer.TokenSpan{ kind: .label_definition, start: 0, end: 3, line: 1, column: 1 }
	index := table.index('#1=', token)
	table.definition(index, token) or { panic(err.msg()) }
	table.target(index, nil_node, -1, .empty_list)
	table.resolve() or { panic(err.msg()) }
	table.release()
	assert caller.used() == before
	caller.pop()
	caller.free()
}

fn test_plain_roots_between_labelled_roots_keep_namespace_reset_and_validation() {
	for alt in [false, true] {
		source := if alt {
			'#1=#(#1#)\nplain\n#1=#(#1#)\n42'
		} else {
			'#1=#(#1#) plain #1=#(#1#) 42'
		}
		d := if alt {
			read_alt(source) or { panic(err.msg()) }
		} else {
			read_all(source) or { panic(err.msg()) }
		}
		assert d.forms.len == 4
		first := d.arena.canonical_id(d.forms[0]) or { panic(err.msg()) }
		third := d.arena.canonical_id(d.forms[2]) or { panic(err.msg()) }
		assert first != third
		assert d.arena.canonical_id(d.arena.vector_at(d.forms[0], 0) or { panic(err.msg()) }) or { panic(err.msg()) } == first
		assert d.arena.canonical_id(d.arena.vector_at(d.forms[2], 0) or { panic(err.msg()) }) or { panic(err.msg()) } == third
		plain := if alt {
			root := d.arena.node(d.forms[1]) or { panic(err.msg()) }
			assert root.kind == .pair
			head := d.arena.node(root.car) or { panic(err.msg()) }
			assert head.abbreviation == .alt_statement
			tail := d.arena.node(root.cdr) or { panic(err.msg()) }
			assert tail.kind == .pair && tail.cdr == nil_node
			tail.car
		} else {
			d.forms[1]
		}
		assert d.arena.symbol_name(plain) or { panic(err.msg()) } == 'plain'
		bad := source + if alt { '\n#1#' } else { ' #1#' }
		if alt {
			if _ := read_alt(bad) {
				assert false
			} else {
				assert err.msg().contains('undefined datum label')
			}
		} else {
			if _ := read_all(bad) {
				assert false
			} else {
				assert err.msg().contains('undefined datum label')
			}
		}
	}
}
