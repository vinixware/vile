module scheme

import arena
import reader

fn test_lexical_context_finds_arbitrary_names_absent_from_the_input() {
	code := &Code{ doc: reader.read_all('(lib:get-x)') or { panic(err) } }
	function := &Function{ code: code }
	mut caller := &Scope{ function: function }
	caller.declare('x')
	caller.declare('not-mentioned')
	context := capture_lexical_syntax_context(caller) or { panic(err) }
	for name in ['x', 'not-mentioned'] {
		binding := lexical_syntax_context_binding(context, name) or { panic('missing ' + name) }
		assert binding.kind == .lexical && isnil(binding.function)
		assert syntax_binding_function_matches(binding, function)
		assert binding.slot == caller.names[name] or { panic('missing original') }
	}
	if _ := lexical_syntax_context_binding(context, 'unbound') {
		assert false
	}
}

fn test_lexical_context_preserves_shadowing_across_shared_and_distinct_functions() {
	code := &Code{ doc: reader.read_all('') or { panic(err) } }
	outer_function := &Function{ code: code }
	inner_function := &Function{ code: code }
	mut outer := &Scope{ function: outer_function }
	outer_x := outer.declare('x')
	outer_y := outer.declare('y')
	mut same_function := &Scope{ parent: outer, function: outer_function }
	inner_x := same_function.declare('x')
	mut inner := &Scope{ parent: same_function, function: inner_function }
	inner_z := inner.declare('z')
	context := capture_lexical_syntax_context(inner) or { panic(err) }
	x := lexical_syntax_context_binding(context, 'x') or { panic('missing x') }
	y := lexical_syntax_context_binding(context, 'y') or { panic('missing y') }
	z := lexical_syntax_context_binding(context, 'z') or { panic('missing z') }
	assert x.slot == inner_x && x.slot != outer_x && y.slot == outer_y && z.slot == inner_z
	assert syntax_binding_function_matches(x, outer_function)
	assert syntax_binding_function_matches(z, inner_function)
	builder := Builder{ code: code, function: inner_function, scope: inner }
	assert builder.syntax_binding_depth(x) or { panic(err) } == 1
	assert builder.syntax_binding_depth(z) or { panic(err) } == 0
}

fn test_lexical_context_snapshot_owns_maps_and_canonical_keyword_names() {
	mut published := arena.new()
	published.push()
	domain := &SyntaxLexicalDomain{}
	mut scratch := arena.new()
	scratch.push()
	mut code := &Code{ doc: reader.read_all('') or { panic(err) } }
	mut generated := code.syntax_arena()
	generated.lexical_domain = domain
	function := &Function{ code: code }
	mut scope := &Scope{ function: function, syntax: &SyntaxBindings{} }
	name := 'dynamic-local-'.clone()
	scope.declare(name)
	scope.syntax.entries['branch'.clone()] = SyntaxBinding{ kind: .keyword, name: 'if'.clone() }
	scratch.pop()
	context := capture_lexical_syntax_context(scope) or { panic(err) }
	scratch.free()
	gc_collect()
	assert lexical_syntax_context_binding(context, 'dynamic-local-') or { panic('missing local') }.kind == .lexical
	keyword := lexical_syntax_context_binding(context, 'branch') or { panic('missing keyword') }
	assert keyword.kind == .keyword && keyword.name == 'if'
	assert published.owns(keyword.name.str)
	published.pop()
	published.free()
}

fn test_lexical_context_empty_scopes_and_repeat_lookups_allocate_no_storage() {
	code := &Code{ doc: reader.read_all('') or { panic(err) } }
	function := &Function{ code: code }
	mut scope := &Scope{ function: function }
	scope.declare('x')
	context := capture_lexical_syntax_context(scope) or { panic(err) }
	empty := &Scope{ function: function }
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	assert isnil(capture_lexical_syntax_context(empty) or { panic(err) })
	assert isnil(capture_lexical_syntax_context(unsafe { nil }) or { panic(err) })
	for _ in 0 .. 1001 {
		assert lexical_syntax_context_binding(context, 'x') or { panic('missing x') }.slot == 0
		if _ := lexical_syntax_context_binding(context, 'missing') {
			assert false
		}
	}
	assert region.used() == before
}

fn test_lexical_context_snapshot_uses_iterative_scope_traversal_for_long_binding_chains() {
	code := &Code{ doc: reader.read_all('') or { panic(err) } }
	function := &Function{ code: code }
	mut cursor := ScopeRef{unsafe { nil }}
	for i in 0 .. 5000 {
		mut scope := &Scope{ parent: cursor.value, function: function }
		scope.declare('n${i}')
		cursor = ScopeRef{scope}
	}
	context := capture_lexical_syntax_context(cursor.value) or { panic(err) }
	for i in [0, 100, 4999] {
		binding := lexical_syntax_context_binding(context, 'n${i}') or { panic('missing binding') }
		assert binding.slot == i && syntax_binding_function_matches(binding, function)
	}
}
