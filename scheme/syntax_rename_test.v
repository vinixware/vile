module scheme

import reader

fn test_input_renaming_preserves_quoted_names_and_defers_use_site_bindings() {
	mut code := &Code{ doc: reader.read_all("(m x x #(x y) 'x 123456789012345678901234567890)") or { panic(err) } }
	function := &Function{ code: code }
	mut scope := &Scope{ function: function }
	mut builder := Builder{ code: code, function: function, scope: scope }
	input := code.doc.forms[0]
	root := builder.rename_syntax(input) or { panic(err) }
	parts := code.nodes(root) or { panic(err) }
	x := code.name(parts[1]) or { panic(err) }
	assert x != 'x'
	assert x == code.name(parts[2]) or { panic(err) }
	assert x == code.name(code.vector_at(parts[3], 0) or { panic(err) }) or { panic(err) }
	assert builder.resolve_binding(x).kind == .global
	scope.declare('x')
	assert builder.resolve_binding(x).kind == .lexical
	assert builder.resolve_binding(x).slot == scope.names['x']
	assert write(code.datum(parts[4]) or { panic(err) }) or { panic(err) } == '(quote x)'
	// An ignored out-of-range number was neither parsed nor copied.
	original := code.nodes(input) or { panic(err) }
	assert parts[5] == original[5]
	count := code.generated.nodes.len
	assert builder.rename_syntax(root) or { panic(err) } == root
	assert code.generated.nodes.len == count
}

fn test_input_contexts_are_distinct_and_already_normalized_fragments_keep_identity() {
	mut code := &Code{ doc: reader.read_all('(m x) (m x)') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	a := builder.rename_syntax(code.doc.forms[0]) or { panic(err) }
	b := builder.rename_syntax(code.doc.forms[1]) or { panic(err) }
	ax := code.nodes(a) or { panic(err) }[1]
	bx := code.nodes(b) or { panic(err) }[1]
	assert code.name(ax) or { panic(err) } != code.name(bx) or { panic(err) }
	assert same_syntax_binding(builder.resolve_binding(code.name(ax) or { panic(err) }), builder.resolve_binding(code.name(bx) or { panic(err) }))
	raw := code.nodes(code.doc.forms[1]) or { panic(err) }[1]
	mixed := code.syntax_list([ax, raw, bx], raw) or { panic(err) }
	result := builder.rename_syntax(mixed) or { panic(err) }
	items := code.nodes(result) or { panic(err) }
	assert items[0] == ax && items[2] == bx
	assert items[1] != raw
	assert code.syntax_renamed(result)
}

fn test_input_renaming_is_iterative_and_preserves_shared_subtrees() {
	mut code := &Code{ doc: reader.read_all('(m ' + 'x '.repeat(20000) + ')') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	root := builder.rename_syntax(code.doc.forms[0]) or { panic(err) }
	assert code.generated.aliases.len == 2
	assert code.syntax_renamed(root)
	assert code.nodes(root) or { panic(err) }.len == 20001
	shared := code.syntax_list([code.doc.forms[0], code.doc.forms[0]], root) or { panic(err) }
	result := builder.rename_syntax(shared) or { panic(err) }
	items := code.nodes(result) or { panic(err) }
	assert items[0] == items[1]
}
