module scheme

import reader

fn freeze_input_graph(source string) (&SyntaxTree, []i32) {
	mut code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	return builder.freeze_syntax_input(code.doc.forms) or { panic(err.msg()) }
}

fn test_syntax_input_self_pair_cycle_has_no_duplicate_root_or_prefix() {
	tree, roots := freeze_input_graph('#1=(x . #1#)')
	assert roots.len == 1
	pair := tree.nodes[roots[0]]
	assert pair.kind == .pair && pair.cdr == roots[0]
	assert tree.nodes.len == 3 // one canonical nil, pair and symbol
	assert tree.symbol_name(pair.car) or { panic('missing x') } == 'x'
	object := wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err.msg()) }
	assert eqv(object, syntax_cdr(object) or { panic(err.msg()) })
}

fn test_syntax_input_self_vector_cycle_keeps_one_canonical_cell() {
	tree, roots := freeze_input_graph('#1=#(#1#)')
	assert roots.len == 1
	vector := tree.nodes[roots[0]]
	assert vector.kind == .vector && vector.cdr == 1
	assert tree.elements[vector.car] == roots[0]
	assert tree.nodes.len == 2
	object := wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err.msg()) }
	assert eqv(object, syntax_vector_ref(object, 0) or { panic(err.msg()) })
}

fn test_syntax_input_mutual_pair_vector_cycles_preserve_both_backedges() {
	tree, roots := freeze_input_graph('#1=(#2=#(#1# #2#) . #1#)')
	pair := tree.nodes[roots[0]]
	assert pair.kind == .pair && pair.cdr == roots[0]
	vector := tree.nodes[pair.car]
	assert vector.kind == .vector && vector.cdr == 2
	assert tree.elements[vector.car] == roots[0]
	assert tree.elements[vector.car + 1] == pair.car
	assert tree.nodes.len == 3
}

fn test_syntax_input_shared_acyclic_fragments_and_scalar_aliases_are_interned_once() {
	tree, roots := freeze_input_graph('(#1=(x y) #1# #2=#(42) #2# #3=hello #3#)')
	mut cursor := roots[0]
	mut elements := []i32{}
	for tree.nodes[cursor].kind == .pair {
		elements << tree.nodes[cursor].car
		cursor = tree.nodes[cursor].cdr
	}
	assert elements.len == 6
	for i in [0, 2, 4] {
		assert elements[i] == elements[i + 1]
	}
	assert tree.symbol_name(elements[4]) or { panic('missing hello') } == 'hello'
}

fn test_syntax_input_cycles_do_not_relax_transformer_definition_validation() {
	for source in ['#1=(x . #1#)', '#1=#(#1#)', '#1=(#2=#(#1#) . #2#)'] {
		mut code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
		mut builder := Builder{ code: code, function: &Function{ code: code } }
		if _tree, _roots := builder.freeze_syntax(code.doc.forms) {
			assert false, source
		} else {
			assert err.msg().contains('circular syntax-rules transformer'), err.msg()
		}
		tree, roots := builder.freeze_syntax_input(code.doc.forms) or { panic(err.msg()) }
		assert tree.nodes[roots[0]].kind in [.pair, .vector]
	}
}

fn test_syntax_input_included_documents_use_distinct_canonical_source_ranges() {
	mut code := &Code{ doc: reader.read_all('#1=(root . #1#)') or { panic(err.msg()) } }
	included := reader.read_all('#1=(included . #1#)') or { panic(err.msg()) }
	included_roots := code.add_source(included, '/tmp/vile-syntax-input-not-a-real-file.scm', reader.no_node) or { panic(err.msg()) }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	roots_in := [code.doc.forms[0], included_roots[0], included_roots[0]]
	tree, roots := builder.freeze_syntax_input(roots_in) or { panic(err.msg()) }
	assert roots[0] != roots[1] && roots[1] == roots[2]
	for root in roots {
		assert tree.nodes[root].cdr == root
	}
	assert tree.symbol_name(tree.nodes[roots[0]].car) or { panic('missing root') } == 'root'
	assert tree.symbol_name(tree.nodes[roots[1]].car) or { panic('missing include') } == 'included'
}

fn test_syntax_input_generated_cycles_are_finite_work_even_without_reader_labels() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err.msg()) } }
	code.enable_datum_graphs()
	x := code.syntax_symbol('x', 'x', reader.no_node) or { panic(err.msg()) }
	pair := code.syntax_pair(x, reader.nil_node, reader.no_node) or { panic(err.msg()) }
	index := -int(pair) - 2
	code.generated.nodes[index] = SyntaxNode{ ...code.generated.nodes[index], cdr: pair }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax_input([pair, pair]) or { panic(err.msg()) }
	assert roots[0] == roots[1] && tree.nodes[roots[0]].cdr == roots[0]
	assert tree.nodes.len == 3
}

fn test_syntax_input_long_flat_lists_iterate_and_keep_identifiers_shared() {
	tree, roots := freeze_input_graph('(' + 'x '.repeat(20000) + ')')
	assert tree.identifiers.len == 1
	mut cursor := roots[0]
	mut length := 0
	for tree.nodes[cursor].kind == .pair {
		assert tree.symbol_name(tree.nodes[cursor].car) or { panic('missing x') } == 'x'
		length++
		cursor = tree.nodes[cursor].cdr
	}
	assert length == 20000 && tree.nodes[cursor].kind == .empty_list
}
