module scheme

import reader

fn detached_syntax_tree() (&SyntaxTree, []i32) {
	mut code := &Code{ doc: reader.read_all('(head x ... #(1 "λ😀"))') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	return builder.freeze_syntax(code.doc.forms) or { panic(err) }
}

fn test_transformer_syntax_keeps_its_own_flat_graph_and_values_after_gc() {
	tree, roots := detached_syntax_tree()
	gc_collect()
	assert roots.len == 1
	root := tree.nodes[roots[0]]
	assert root.kind == .pair
	assert tree.symbol_name(root.car) or { panic('missing symbol') } == 'head'
	second := tree.nodes[root.cdr]
	assert tree.symbol_name(second.car) or { panic('missing symbol') } == 'x'
	third := tree.nodes[second.cdr]
	assert tree.ellipsis(third.car)
	last := tree.nodes[third.cdr]
	vector := tree.nodes[last.car]
	assert vector.kind == .vector && vector.cdr == 2
	first := tree.nodes[tree.elements[vector.car]]
	assert tree.values[first.car].as_integer() or { panic(err) } == 1
	text := tree.nodes[tree.elements[vector.car + 1]]
	assert tree.values[text.car].as_string() or { panic(err) } == 'λ😀'
	for identifier in tree.identifiers {
		assert isnil(identifier.binding.function)
	}
	assert sizeof(SyntaxTreeNode) == 12
}

fn test_transformer_freezing_handles_long_flat_lists_without_recursive_cdr_walks() {
	mut code := &Code{ doc: reader.read_all('(' + 'x '.repeat(20000) + ')') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err) }
	assert tree.identifiers.len == 1
	mut cursor := roots[0]
	mut length := 0
	for tree.nodes[cursor].kind == .pair {
		length++
		cursor = tree.nodes[cursor].cdr
	}
	assert length == 20000
	assert tree.nodes[cursor].kind == .empty_list
}
