module scheme

import arena
import reader

fn test_lookup_context_snapshots_global_locations_and_staged_shadowing() {
	mut known := {
		'x':  7
		'if': 8
	}
	mut syntax := &SyntaxBindings{}
	syntax.entries['branch'] = SyntaxBinding{ kind: .keyword, name: 'if' }
	mut code := &Code{ doc: reader.read_all('') or { panic(err) }, known_globals: &known, syntax_base: syntax, keyword_variables: ['if'] }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	old := builder.capture_syntax_lookup_context() or { panic(err) }
	known['x'] = 99
	syntax.entries['branch'] = SyntaxBinding{ kind: .keyword, name: 'begin' }
	mut generated := code.syntax_arena()
	generated.globals['branch'] = SyntaxBinding{ kind: .global, name: 'branch', global_slot: 12 }
	new := builder.capture_syntax_lookup_context() or { panic(err) }
	assert old.binding('x').global_slot == 7 && new.binding('x').global_slot == 99
	assert old.binding('branch').kind == .keyword && old.binding('branch').name == 'if'
	assert new.binding('branch').kind == .global && new.binding('branch').global_slot == 12
	assert old.binding('if').kind == .global && old.binding('if').global_slot == 8
	assert old.binding('lambda').kind == .keyword
	assert old.binding('absent').unbound
}

fn test_lookup_context_uses_caller_locations_even_when_keyword_is_from_a_provider_library() {
	caller := &Namespace{ writable: true }
	provider := &Namespace{ writable: true }
	mut known := {
		'x': 42
	}
	mut syntax := &SyntaxBindings{}
	syntax.entries['get-x'] = SyntaxBinding{ kind: .transformer, name: 'get-x', namespace: provider, top_level: true, transformer: &SyntaxTransformer{} }
	code := &Code{ doc: reader.read_all('(get-x)') or { panic(err) }, namespace: caller, known_globals: &known, syntax_base: syntax }
	function := &Function{ code: code }
	mut scope := &Scope{ function: function }
	scope.declare('not-in-input')
	mut builder := Builder{ code: code, function: function, scope: scope }
	context := builder.capture_syntax_lookup_context() or { panic(err) }
	assert voidptr(context.binding('get-x').namespace) == voidptr(provider)
	assert context.binding('x').global_slot == 42
	assert voidptr(context.binding('x').namespace) == voidptr(caller)
	assert context.binding('not-in-input').kind == .lexical
	assert isnil(context.binding('not-in-input').function)
	assert voidptr(context.binding('missing').namespace) == voidptr(caller)
}

fn test_lookup_context_respects_explicit_namespace_syntax_and_reserved_lowering() {
	code := &Code{ doc: reader.read_all('') or { panic(err) }, namespace: &Namespace{ implicit_syntax: false } }
	mut scope := &Scope{ function: &Function{ code: code } }
	scope.declare('vile:statement')
	mut builder := Builder{ code: code, function: scope.function, scope: scope }
	context := builder.capture_syntax_lookup_context() or { panic(err) }
	assert context.binding('if').unbound
	assert context.binding('vile:statement').kind == .keyword
	assert context.binding('vile:statement').name == implicit_statement_name
}

fn test_lookup_context_retains_no_compiler_storage_and_repeated_lookup_allocates_nothing() {
	mut published := arena.new()
	published.push()
	mut scratch := arena.new()
	scratch.push()
	mut known := {
		'dynamic-global'.clone(): 17
	}
	mut syntax := &SyntaxBindings{}
	syntax.entries['branch'.clone()] = SyntaxBinding{ kind: .keyword, name: 'if'.clone() }
	code := &Code{ doc: reader.read_all('') or { panic(err) }, known_globals: &known, syntax_base: syntax, keyword_variables: ['lambda'.clone()] }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	scratch.pop()
	context := builder.capture_syntax_lookup_context() or { panic(err) }
	scratch.free()
	gc_collect()
	assert context.binding('lambda').unbound
	assert published.owns(context.keyword_variables[0].str)
	assert context.binding('branch').name == 'if'
	assert published.owns(context.binding('branch').name.str)
	before := published.used()
	for _ in 0 .. 1001 {
		assert context.binding('dynamic-global').global_slot == 17
		assert context.binding('branch').kind == .keyword
		assert context.binding('absent').unbound
	}
	assert published.used() == before
	published.pop()
	published.free()
}

fn test_lookup_context_preserves_exact_alias_resolution_and_live_capture_updates() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err) } }
	function := &Function{ code: code }
	mut caller := &Scope{ function: function }
	slot := caller.declare('x')
	mut builder := Builder{ code: code, function: function, scope: caller }
	// Captured aliases can have stale original binding metadata; live use-site
	// lookup must win, just as it does in the compiler.
	capture := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'stale', unbound: true }, use_site: true, use_scope: caller, use_name: 'x' }) or { panic(err) }
	keyword := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .keyword, name: 'if' } }) or { panic(err) }
	introduced := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .lexical, name: 'x', function: function, slot: slot } }) or { panic(err) }
	context := builder.capture_syntax_lookup_context() or { panic(err) }
	for key in [capture, keyword, introduced] {
		assert same_syntax_binding(context.binding(key), builder.resolve_binding(key))
		assert isnil(context.binding(key).function)
	}
	assert context.binding(capture).kind == .lexical
	assert context.binding(capture).slot == slot
	assert context.binding(keyword).name == 'if'
}
