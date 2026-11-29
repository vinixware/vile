module scheme

import arena
import reader

fn test_frozen_lexical_bindings_keep_domain_and_slot_without_function_backreferences() {
	mut code := &Code{ doc: reader.read_all('x') or { panic(err) } }
	function := &Function{ code: code }
	mut scope := &Scope{ function: function }
	scope.declare('x')
	mut builder := Builder{ code: code, function: function, scope: scope }
	live := builder.resolve_binding('x')
	tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err) }
	binding := tree.identifiers[tree.nodes[roots[0]].car].binding
	assert binding.kind == .lexical && binding.slot == live.slot
	assert isnil(binding.function) && isnil(binding.transformer)
	assert isnil(binding.namespace) && isnil(binding.introduced_namespace)
	assert !isnil(binding.lexical_domain) && binding.lexical_id != 0
	assert same_syntax_binding(binding, live) && same_syntax_binding(live, binding)
	assert builder.syntax_binding_depth(binding) or { panic(err) } == 0
	assert function.syntax_identity == binding.lexical_id
	code.freeze_syntax_locations()
	assert voidptr(code.generated.lexical_domain) == voidptr(binding.lexical_domain)
}

fn test_detached_lexical_binding_domains_distinguish_equal_local_ids_and_slots() {
	mut bindings := []SyntaxBinding{}
	for _ in 0 .. 2 {
		code := &Code{ doc: reader.read_all('') or { panic(err) }, syntax_seed: 42 }
		function := &Function{ code: code }
		bindings << freeze_syntax_binding(SyntaxBinding{ kind: .lexical, function: function, slot: 0 }) or { panic(err) }
	}
	assert bindings[0].lexical_id == bindings[1].lexical_id
	assert !same_syntax_binding(bindings[0], bindings[1])
	assert !isnil(bindings[0].lexical_domain) && !isnil(bindings[1].lexical_domain)
	assert voidptr(bindings[0].lexical_domain) != voidptr(bindings[1].lexical_domain)
}

fn test_detached_bindings_resolve_active_function_boundaries_without_scope_copies() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err) } }
	outer := &Function{ code: code }
	inner := &Function{ code: code }
	root := &Scope{ function: outer }
	shared := &Scope{ parent: root, function: outer }
	child := &Scope{ parent: shared, function: inner }
	region := &Scope{ parent: child, function: inner }
	binding := freeze_syntax_binding(SyntaxBinding{ kind: .lexical, function: outer, slot: 7 }) or { panic(err) }
	builder := Builder{ code: code, function: inner, scope: region }
	assert builder.syntax_binding_depth(binding) or { panic(err) } == 1
	assert !syntax_binding_function_matches(binding, inner)
	assert syntax_binding_function_matches(binding, outer)
	unrelated := Builder{ code: code, function: inner, scope: &Scope{ function: inner } }
	if _ := unrelated.syntax_binding_depth(binding) {
		assert false
	} else {
		assert err.msg().contains('outside its binding region')
	}
}

fn test_repeat_detachment_and_binding_comparison_allocate_no_additional_storage() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	code := &Code{ doc: reader.read_all('') or { panic(err) } }
	function := &Function{ code: code }
	live := SyntaxBinding{ kind: .lexical, name: 'x', function: function, slot: 3 }
	detached := freeze_syntax_binding(live) or { panic(err) }
	before := region.used()
	for _ in 0 .. 1001 {
		copy := freeze_syntax_binding(live) or { panic(err) }
		assert same_syntax_binding(detached, copy)
		assert same_syntax_binding(live, copy)
		assert same_syntax_binding(copy, live)
		assert isnil(copy.function)
	}
	assert region.used() == before
}

fn test_lexical_identity_overflow_fails_before_publishing_or_reusing_an_id() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err) } }
	mut domain := code.syntax_identity_domain()
	domain.next = u32(0xffffffff)
	function := &Function{ code: code }
	if _ := freeze_syntax_binding(SyntaxBinding{ kind: .lexical, function: function, slot: 0 }) {
		assert false
	} else {
		assert err.msg().contains('identity limit exceeded')
	}
	assert function.syntax_identity == 0 && domain.next == u32(0xffffffff)
}

fn test_detached_lexical_syntax_releases_compiler_objects_but_keeps_publication_owned_metadata() {
	mut published := arena.new()
	published.push()
	// Explicit clone prevents compile-time string folding from giving this
	// ownership fixture static storage instead of arena storage.
	owned_name := ('published-name-' + 'x'.repeat(4096)).clone()
	domain := &SyntaxLexicalDomain{}
	wrap := fresh_syntax_mark(unsafe { nil })
	assert published.owns(owned_name.str)
	assert published.owns(domain)
	assert published.owns(wrap)
	mut scratch := arena.new()
	scratch.push()
	// The source, cached compiler objects, scope maps and generated arena are
	// transient. Persistent handles are deliberately owned by the VM/publication
	// region, as required by the normal compiler ownership contract.
	source := owned_name.clone()
	mut code := &Code{ doc: reader.read_all(source) or { panic(err) } }
	code.names[code.doc.forms[0]] = owned_name
	function := &Function{ code: code }
	mut scope := &Scope{ function: function }
	scope.declare(owned_name)
	mut generated := code.syntax_arena()
	generated.lexical_domain = domain
	generated.aliases[owned_name] = IdentifierAlias{ binding: SyntaxBinding{ kind: .lexical, name: owned_name, function: function, slot: 0 }, use_site: true, use_scope: scope, use_name: owned_name, wrap: wrap }
	mut builder := Builder{ code: code, function: function, scope: scope }
	assert scratch.owns(code) && scratch.owns(function) && scratch.owns(source.str)
	assert !scratch.owns(domain) && !scratch.owns(wrap)
	scratch.pop()
	tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err) }
	assert isnil(tree.identifiers[0].binding.function)
	assert published.owns(tree.identifiers[0].name.str)
	assert voidptr(tree.identifiers[0].binding.lexical_domain) == voidptr(domain)
	assert voidptr(tree.identifiers[0].wrap) == voidptr(wrap)
	scratch.free()
	gc_collect()
	assert tree.nodes[roots[0]].kind == .symbol
	binding := tree.identifiers[0].binding
	assert binding.kind == .lexical && binding.lexical_id == 1
	assert same_syntax_binding(binding, binding)
	object := wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err) }
	assert free_syntax_identifier_equal(object, object) or { panic(err) }
	assert syntax_identifier_info(object) or { panic(err) }.raw_name == owned_name
	published.pop()
	published.free()
}

fn test_frozen_lexical_template_aliases_preserve_assignment_under_shadowing() {
	mut vm := new()
	value := vm.eval('(let ((x 40))
 (let-syntax ((next (syntax-rules () ((_) (begin (set! x (+ x 1)) x)))))
   (let ((x 99)) (list (next) (next) x))))') or { panic(err) }
	assert write(value) or { panic(err) } == '(41 42 99)'
}

fn test_local_enumeration_transformers_retain_detached_lexical_locations() {
	mut vm := new()
	assert vm.eval('(let () (define-enumeration color (red green) colors)
 (let-syntax ((saved (syntax-rules () ((_) (colors red)))))
   (let ((color 0) (colors 0)) (enum-set-member? (quote red) (saved)))))') or { panic(err) }.is_true()
}
