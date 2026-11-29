module scheme

import reader

fn test_definition_site_lexical_references_keep_mutable_locations_through_shadowing() {
	mut code := &Code{ doc: reader.read_all('(macro-call)') or { panic(err) }, syntax_seed: 42 }
	origin := code.doc.forms[0]
	function := &Function{ code: code, params: 1 }
	mut scope := &Scope{ function: function }
	scope.declare('original')
	alias := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .lexical, function: function, slot: 0 } }) or { panic(err) }
	reference := code.syntax_symbol(alias, 'original', origin) or { panic(err) }
	plus := code.syntax_symbol('+', '+', origin) or { panic(err) }
	one := code.syntax_atom(integer(1), origin) or { panic(err) }
	increment := code.syntax_list([plus, reference, one], origin) or { panic(err) }
	set := code.syntax_symbol('set!', 'set!', origin) or { panic(err) }
	assign := code.syntax_list([set, reference, increment], origin) or { panic(err) }
	list_head := code.syntax_symbol('list', 'list', origin) or { panic(err) }
	shadow := code.syntax_symbol('original', 'original', origin) or { panic(err) }
	result := code.syntax_list([list_head, reference, shadow], origin) or { panic(err) }
	mut builder := Builder{ code: code, function: function, scope: scope }
	builder.make_closure(builder.source_child(['original'], '', [assign, result]), origin)
	builder.emit(.ret, 0, 0, origin)
	finalize_captures(function)
	code.freeze_syntax_locations()
	assert code.generated.aliases.len == 0
	mut vm := new()
	outer := procedure_value(&Procedure{ mode: .closure, owner: vm.owner, function: function })
	inner := vm.call(outer, [integer(40)]) or { panic(err) }
	gc_collect()
	assert write(vm.call(inner, [integer(99)]) or { panic(err) }) or { panic(err) } == '(41 99)'
	assert write(vm.call(inner, [integer(100)]) or { panic(err) }) or { panic(err) } == '(42 100)'
}

fn test_definition_site_global_and_keyword_aliases_ignore_unrelated_use_site_variables() {
	mut code := &Code{ doc: reader.read_all('(macro-call)') or { panic(err) } }
	origin := code.doc.forms[0]
	function := &Function{ code: code }
	global_name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: '+' } }) or { panic(err) }
	keyword_name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .keyword, name: 'if' } }) or { panic(err) }
	plus := code.syntax_symbol(global_name, '+', origin) or { panic(err) }
	condition := code.syntax_symbol(keyword_name, 'if', origin) or { panic(err) }
	twenty := code.syntax_atom(integer(20), origin) or { panic(err) }
	twentytwo := code.syntax_atom(integer(22), origin) or { panic(err) }
	test := code.syntax_atom(boolean(true), origin) or { panic(err) }
	sum := code.syntax_list([plus, twenty, twentytwo], origin) or { panic(err) }
	form := code.syntax_list([condition, test, sum, twenty], origin) or { panic(err) }
	mut builder := Builder{ code: code, function: function }
	builder.make_closure(builder.source_child(['+', 'if'], '', [form]), origin)
	builder.emit(.ret, 0, 0, origin)
	finalize_captures(function)
	code.freeze_syntax_locations()
	mut vm := new()
	outer := procedure_value(&Procedure{ mode: .closure, owner: vm.owner, function: function })
	inner := vm.call(outer, []) or { panic(err) }
	times := vm.lookup('*') or { panic(err) }
	assert vm.call(inner, [times, integer(0)]) or { panic(err) }.as_integer() or { panic(err) } == 42
	// A global alias identifies a location rather than freezing its old value.
	vm.define('+', times) or { panic(err) }
	assert vm.call(inner, [integer(0), integer(0)]) or { panic(err) }.as_integer() or { panic(err) } == 440
}

fn test_use_site_identifiers_observe_later_body_bindings_without_capture_by_other_scopes() {
	mut code := &Code{ doc: reader.read_all('identifier') or { panic(err) } }
	function := &Function{ code: code }
	mut scope := &Scope{ function: function }
	mut builder := Builder{ code: code, function: function, scope: scope }
	name := code.identifier_alias(IdentifierAlias{ use_site: true, use_scope: scope, use_name: 'x', binding: SyntaxBinding{ kind: .global, name: 'x' } }) or { panic(err) }
	assert builder.resolve_binding(name).kind == .global
	root_slot := builder.declare_definition(name)
	assert same_syntax_binding(builder.resolve_binding(name), builder.resolve_binding('x'))
	child_function := &Function{ code: code }
	mut child_scope := &Scope{ parent: scope, function: child_function }
	child_scope.declare('x')
	child := Builder{ code: code, function: child_function, scope: child_scope }
	assert child.resolve_binding(name).slot == root_slot
	assert voidptr(child.resolve_binding(name).function) == voidptr(function)
	assert !same_syntax_binding(child.resolve_binding(name), child.resolve_binding('x'))
}
