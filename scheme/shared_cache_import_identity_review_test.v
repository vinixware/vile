module scheme

import reader

struct SharedCacheImportAtomCase {
	value    Value
	expected string
}

fn test_all_imported_generated_atomic_datums_keep_their_original_detached_identity() {
	cp := character(`λ`) or { panic(err.msg()) }
	for row in [
		SharedCacheImportAtomCase{string_value('wanted'), '("wanted")'},
		SharedCacheImportAtomCase{bytevector([u8(1), 2]), '(#u8(1 2))'},
		SharedCacheImportAtomCase{integer(42), '(42)'},
		SharedCacheImportAtomCase{cp, '(#\\λ)'},
		SharedCacheImportAtomCase{boolean(true), '(#t)'},
		SharedCacheImportAtomCase{text_value(.symbol, 'wanted'), '(wanted)'},
		SharedCacheImportAtomCase{nil_value(), '(())'},
	] {
		mut vm := new()
		mut parent := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), unsafe { nil }, '')
		parent.enable_datum_graphs()
		old_text := parent.syntax_atom(string_value('old'), reader.no_node) or { panic(err.msg()) }
		old_pair := parent.syntax_pair(old_text, reader.nil_node, reader.no_node) or { panic(err.msg()) }
		parent.datum(old_pair) or { panic(err.msg()) }
		wanted := parent.syntax_atom(row.value, reader.no_node) or { panic(err.msg()) }
		root := parent.syntax_pair(wanted, reader.nil_node, reader.no_node) or { panic(err.msg()) }
		// Library declarations detach subtrees using the parent's seed. A new
		// local atomic node index must not hit the cached unrelated parent pair.
		mut detached := &Code{ doc: parent.doc, syntax_seed: parent.syntax_seed }
		detached.enable_datum_graphs()
		detached.graphs.literals = parent.graph_literal_owner()
		mut importer := SourceImporter{ parent: parent, code: detached }
		assert importer.reference(reader.nil_node) or { panic(err.msg()) } == reader.nil_node
		assert importer.reference(reader.no_node) or { panic(err.msg()) } == reader.no_node
		assert isnil(detached.generated)
		imported := importer.import_form(root) or { panic(err.msg()) }
		actual := write(detached.datum(imported) or { panic(err.msg()) }) or { panic(err.msg()) }
		assert actual == row.expected, '${row.value.tag}: ${actual}'
	}
}

fn test_interned_symbol_spellings_do_not_merge_distinct_imported_node_identities() {
	mut vm := new()
	mut parent := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), unsafe { nil }, '')
	parent.enable_datum_graphs()
	one := parent.syntax_symbol('same', 'same', reader.no_node) or { panic(err.msg()) }
	two := parent.syntax_symbol('same', 'same', reader.no_node) or { panic(err.msg()) }
	mut detached := &Code{ doc: parent.doc, syntax_seed: parent.syntax_seed }
	detached.enable_datum_graphs()
	mut importer := SourceImporter{ parent: parent, code: detached }
	first := importer.reference(two) or { panic(err.msg()) }
	second := importer.reference(one) or { panic(err.msg()) }
	assert first != second
	assert detached.generated.nodes[-int(first) - 2].car == detached.generated.nodes[-int(second) - 2].car
	first_identity := detached.source_graph_identity(first) or { panic(err.msg()) }
	second_identity := detached.source_graph_identity(second) or { panic(err.msg()) }
	assert first_identity.seed == parent.syntax_seed && first_identity.node == two
	assert second_identity.seed == parent.syntax_seed && second_identity.node == one
}
