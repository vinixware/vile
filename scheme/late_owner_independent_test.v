module scheme

import arena
import reader

// Independent active-VM ownership/fence counterexamples. Authored, not run.
fn review_active_free(mut vm VM, left Value, right Value) !bool {
	predicate := vm.lookup('free-identifier=?')!
	value := vm.call(predicate, [left, right])!
	return value.as_boolean()
}

// Full foreign late lookup is an embedding-policy choice. If not supported,
// reject it explicitly; do not silently give a wrong active-VM-dependent answer.
fn review_foreign_free_or_reject(mut vm VM, left Value, right Value, expected bool) {
	if actual := review_active_free(mut vm, left, right) {
		assert actual == expected
	} else {
		assert err is EvalError
		assert err.msg().contains('VM') || err.msg().contains('owner'), err.msg()
	}
}

fn test_independent_foreign_late_pair_is_intrinsic_or_explicitly_rejected() {
	mut a := new()
	mut b := new()
	before := a.eval('(syntax late-x)') or { panic(err.msg()) }
	a.define('late-x', integer(42)) or { panic(err.msg()) }
	after := a.eval('(syntax late-x)') or { panic(err.msg()) }
	assert review_active_free(mut a, before, after) or { panic(err.msg()) }
	review_foreign_free_or_reject(mut b, before, after, true)
}

fn test_independent_foreign_unbound_names_never_resolve_through_unrelated_active_root_aliases() {
	mut a := new()
	mut b := new()
	x := a.eval('(syntax late-x)') or { panic(err.msg()) }
	y := a.eval('(syntax late-y)') or { panic(err.msg()) }
	slot := b.bind_global('late-x', integer(42))
	b.bind_global_alias_in(unsafe { nil }, 'late-y', slot) or { panic(err.msg()) }
	bx := b.eval('(syntax late-x)') or { panic(err.msg()) }
	by := b.eval('(syntax late-y)') or { panic(err.msg()) }
	assert review_active_free(mut b, bx, by) or { panic(err.msg()) }
	assert !(review_active_free(mut a, x, y) or { panic(err.msg()) })
	review_foreign_free_or_reject(mut b, x, y, false)
}

fn test_independent_already_bound_foreign_pairs_keep_detached_owner_and_location_semantics() {
	mut a := new()
	mut b := new()
	a.define('same-name', integer(42)) or { panic(err.msg()) }
	b.define('same-name', integer(42)) or { panic(err.msg()) }
	ax := a.eval('(syntax same-name)') or { panic(err.msg()) }
	ax2 := a.eval('(syntax same-name)') or { panic(err.msg()) }
	bx := b.eval('(syntax same-name)') or { panic(err.msg()) }
	assert review_active_free(mut b, ax, ax2) or { panic(err.msg()) }
	assert !(review_active_free(mut a, ax, bx) or { panic(err.msg()) })
	assert !(review_active_free(mut b, ax, bx) or { panic(err.msg()) })
}

fn test_independent_runtime_literals_do_not_treat_foreign_stale_unbound_ids_as_own_late_names() {
	mut a := new()
	mut b := new()
	atom := b.eval('(syntax late-token)') or { panic(err.msg()) }
	wrapped_list := b.eval('(syntax (late-token))') or { panic(err.msg()) }
	root_matcher := a.eval('(lambda (input) (syntax-case input (late-token) (late-token #t) (_ #f)))') or { panic(err.msg()) }
	list_matcher := a.eval('(lambda (input) (syntax-case input (late-token) ((late-token) #t) (_ #f)))') or { panic(err.msg()) }
	b.define('late-token', integer(42)) or { panic(err.msg()) }
	for pair in [[root_matcher, atom], [list_matcher, wrapped_list],
		[list_matcher, cons(atom, nil_value())]] {
		if result := a.call(pair[0], [pair[1]]) {
			assert !(result.as_boolean() or { panic(err.msg()) })
		} else {
			assert err is EvalError
			assert err.msg().contains('VM') || err.msg().contains('owner'), err.msg()
		}
	}
}

fn test_independent_late_namespace_imports_resolve_original_alias_location_and_literal_owner() {
	mut vm := new()
	destination := vm.new_environment() or { panic(err.msg()) }
	provider := vm.new_environment() or { panic(err.msg()) }
	old := vm.eval_in('(syntax future)', destination) or { panic(err.msg()) }
	matcher := vm.eval_in('(lambda (input) (syntax-case input (future) (future #t) (_ #f)))', destination) or { panic(err.msg()) }
	vm.define_in(provider, 'source-name', integer(42)) or { panic(err.msg()) }
	vm.import_bindings(destination, provider, {
		'source-name': 'future'
	}) or { panic(err.msg()) }
	source := vm.eval_in('(syntax source-name)', provider) or { panic(err.msg()) }
	assert review_active_free(mut vm, old, source) or { panic(err.msg()) }
	assert (vm.call(matcher, [source]) or { panic(err.msg()) }).as_boolean() or { panic(err.msg()) }
	vm.define('future', integer(99)) or { panic(err.msg()) }
	root := vm.eval('(syntax future)') or { panic(err.msg()) }
	assert !(review_active_free(mut vm, old, root) or { panic(err.msg()) })
}

fn test_independent_late_private_lookup_keeps_frozen_capture_birth_fence() {
	mut vm := new()
	mut code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), unsafe { nil }, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	mut expansion := SyntaxExpansion{ domain: builder.syntax_mark_domain() }
	wrap := expansion.transcription_wrap(unsafe { nil })
	mut scratch := arena.new(chunk_size: 1024)
	key := syntax_capture_family(wrap, scratch) + '/x'
	scratch.free()
	older_slot := vm.bind_global(key, integer(99))
	name := code.identifier_alias(IdentifierAlias{
		binding:         SyntaxBinding{ kind: .global, name: 'x', unbound: true }
		wrap:            wrap
		capture_key:     key
		capture_globals: vm.globals.len
	}) or { panic(err.msg()) }
	node := code.syntax_symbol(name, 'x', reader.no_node) or { panic(err.msg()) }
	tree, roots := builder.freeze_syntax_input([node]) or { panic(err.msg()) }
	context := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	unresolved := wrapped_syntax(&SyntaxObjectData{ tree: tree, context: context, owner: vm.owner }, int(roots[0])) or { panic(err.msg()) }
	assert (syntax_identifier_info(unresolved) or { panic(err.msg()) }).binding.unbound
	private_tree := &SyntaxTree{
		nodes:       [SyntaxTreeNode{ kind: .symbol, car: 0 }]
		identifiers: [SyntaxIdentifier{ name: key, raw_name: 'x', binding: SyntaxBinding{ kind: .global, name: key, global_slot: older_slot }, wrap: wrap }]
	}
	older_private := wrapped_syntax(&SyntaxObjectData{ tree: private_tree, context: context, owner: vm.owner }, 0) or { panic(err.msg()) }
	assert bound_syntax_identifier_equal(unresolved, older_private) or { panic(err.msg()) }
	code.release_compile_borrows()
	assert !(review_active_free(mut vm, unresolved, older_private) or { panic(err.msg()) })
	vm.define('x', integer(42)) or { panic(err.msg()) }
	public := vm.eval('(syntax x)') or { panic(err.msg()) }
	assert review_active_free(mut vm, unresolved, public) or { panic(err.msg()) }
	assert !(review_active_free(mut vm, unresolved, older_private) or { panic(err.msg()) })
}

fn test_independent_owner_root_lookup_survives_canonical_map_growth_and_foreign_comparison() {
	mut owner_vm := new()
	mut observer := new()
	before := owner_vm.eval('(syntax after-growth)') or { panic(err.msg()) }
	for i in 0 .. 4096 {
		owner_vm.bind_global('growth-padding-${i}', integer(i))
	}
	owner_vm.define('after-growth', integer(42)) or { panic(err.msg()) }
	after := owner_vm.eval('(syntax after-growth)') or { panic(err.msg()) }
	gc_collect()
	assert review_active_free(mut owner_vm, before, after) or { panic(err.msg()) }
	assert review_active_free(mut observer, before, after) or { panic(err.msg()) }
}

fn test_independent_owner_lookup_pure_eval_in_borrowed_regions_leaves_no_freed_metadata_root() {
	mut vm := new()
	vm.eval("(define-syntax pass (lambda (stx) (syntax-case stx () ((_ e) #'e)))) (pass 0)") or { panic(err.msg()) }
	assert !isnil(vm.owner.syntax_domain)
	before_globals := vm.globals.len
	for _ in 0 .. 4 {
		mut temporary := arena.new(chunk_size: 1048576)
		temporary.push()
		result := vm.eval('(pass 42)') or { panic(err.msg()) }
		assert result.as_integer() or { panic(err.msg()) } == 42
		equal := vm.eval("(free-identifier=? #'pure-unknown #'pure-unknown)") or { panic(err.msg()) }
		assert equal.as_boolean() or { panic(err.msg()) }
		temporary.pop()
		temporary.free()
		gc_collect()
		// Lookup the same unresolved spelling after releasing all temporary syntax.
		assert (vm.eval("(free-identifier=? #'pure-unknown #'pure-unknown)") or { panic(err.msg()) }).as_boolean() or { panic(err.msg()) }
		assert (vm.eval('(pass 43)') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 43
	}
	assert vm.globals.len == before_globals
}

fn test_independent_syntax_import_provider_links_do_not_cycle_on_self_or_roundtrip_imports() {
	mut vm := new()
	a := vm.new_environment() or { panic(err.msg()) }
	b := vm.new_environment() or { panic(err.msg()) }
	before_a := vm.eval_in('(syntax keyword)', a) or { panic(err.msg()) }
	before_b := vm.eval_in('(syntax alias)', b) or { panic(err.msg()) }
	vm.eval_in('(define-syntax keyword (syntax-rules () ((_) 42)))', a) or { panic(err.msg()) }
	vm.import_bindings(a, a, {
		'keyword': 'keyword'
	}) or { panic(err.msg()) }
	current := vm.eval_in('(syntax keyword)', a) or { panic(err.msg()) }
	assert review_active_free(mut vm, before_a, current) or { panic(err.msg()) }
	vm.import_bindings(b, a, {
		'keyword': 'alias'
	}) or { panic(err.msg()) }
	assert review_active_free(mut vm, before_b, current) or { panic(err.msg()) }
	vm.import_bindings(a, b, {
		'alias': 'keyword'
	}) or { panic(err.msg()) }
	assert review_active_free(mut vm, before_a, current) or { panic(err.msg()) }
	assert review_active_free(mut vm, before_b, current) or { panic(err.msg()) }
}
