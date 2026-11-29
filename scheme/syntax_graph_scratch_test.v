module scheme

import reader

fn test_syntax_freezing_retries_after_cycle_error_and_keeps_detached_graph() {
	mut code := &Code{ doc: reader.read_all('#1=(head . #1#)') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	if _, _ := builder.freeze_syntax(code.doc.forms) {
		assert false
	} else {
		assert err.msg().contains('circular') || err.msg().contains('cyclic'), err.msg()
	}
	tree, roots := builder.freeze_syntax_input(code.doc.forms) or { panic(err) }
	frozen := wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err) }
	code.freeze_syntax_locations()
	gc_collect()
	value := syntax_to_datum(frozen) or { panic(err) }
	pair := value.pair_pointer()
	assert pair.car.symbol_name() or { panic(err) } == 'head'
	assert pair.cdr.pointer() == value.pointer()
}

fn test_importer_cleanup_preserves_multi_form_sharing_and_can_be_reused() {
	mut parent := &Code{}
	symbol := parent.syntax_symbol('kept-binding'.clone(), 'kept-public'.clone(), reader.no_node) or { panic(err) }
	text := parent.syntax_atom(string_value('kept λ😀'), reader.no_node) or { panic(err) }
	shared := parent.syntax_vector([symbol, text], reader.no_node) or { panic(err) }
	one := parent.syntax_pair(shared, reader.nil_node, reader.no_node) or { panic(err) }
	two := parent.syntax_vector([shared], reader.no_node) or { panic(err) }
	mut target := &Code{}
	mut importer := SourceImporter{ parent: parent, code: target }
	first := importer.import_form(one) or { panic(err) }
	second := importer.import_form(two) or { panic(err) }
	first_child := (target.node(first) or { panic(err) }).car
	assert (target.vector_at(second, 0) or { panic(err) }) == first_child
	importer.release_scratch()
	// A consumed map header must be replaced before a subsequent invocation.
	third := importer.import_form(two) or { panic(err) }
	assert third != second
	importer.release_scratch()
	importer.release_scratch()
	parent.freeze_syntax_locations()
	gc_collect()
	first_value := target.datum(first) or { panic(err) }
	second_value := target.datum(second) or { panic(err) }
	assert first_value.pair_pointer().car.pointer() == second_value.vector_pointer().items[0].pointer()
	assert write(first_value) or { panic(err) } == '(#(kept-public "kept λ😀"))'
	assert write(target.datum(third) or { panic(err) }) or { panic(err) } == '#(#(kept-public "kept λ😀"))'
}
