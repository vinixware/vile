module scheme

import reader
import arena

// Independent semantic invalidation oracles for an immutable VM-backed base cache.
// Authored against source61 APIs; not compiled or executed by this reviewer.
fn review_global_snapshot(mut vm VM, space &Namespace) &SyntaxLookupContext {
	code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), space, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	context := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	code.release_compile_borrows()
	return context
}

fn review_cache_builder(mut vm VM, space &Namespace) &Builder {
	code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), space, '')
	return &Builder{ code: code, function: &Function{ code: code } }
}

fn review_assert_same_code_cache_hit(mut builder Builder) {
	_ := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	assert !isnil(builder.code.procedural) && !isnil(builder.code.procedural.globals_cache)
	prior := builder.code.procedural.globals_cache.snapshot
	_ := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	assert voidptr(prior) == voidptr(builder.code.procedural.globals_cache.snapshot)
}

fn test_independent_context_cache_tracks_syntax_replacement_and_same_slot_variable_restore() {
	mut vm := new()
	vm.define('tracked', integer(1)) or { panic(err.msg()) }
	slot := (*vm.bindings)['tracked']
	first := &SyntaxTransformer{}
	second := &SyntaxTransformer{}
	vm.bind_syntax('tracked', first)
	before := review_global_snapshot(mut vm, unsafe { nil })
	vm.bind_syntax('tracked', second)
	middle := review_global_snapshot(mut vm, unsafe { nil })
	assert before.binding('tracked').kind == .transformer
	assert voidptr(before.binding('tracked').transformer) == voidptr(first)
	assert middle.binding('tracked').kind == .transformer
	assert voidptr(middle.binding('tracked').transformer) == voidptr(second)
	vm.define('tracked', integer(42)) or { panic(err.msg()) }
	after := review_global_snapshot(mut vm, unsafe { nil })
	assert after.binding('tracked').kind == .global && after.binding('tracked').global_slot == slot
	assert voidptr(before.binding('tracked').transformer) == voidptr(first)
	assert voidptr(middle.binding('tracked').transformer) == voidptr(second)
	old_keyword := review_global_snapshot(mut vm, unsafe { nil })
	vm.define('if', integer(99)) or { panic(err.msg()) }
	new_keyword := review_global_snapshot(mut vm, unsafe { nil })
	assert old_keyword.binding('if').kind == .keyword
	assert new_keyword.binding('if').kind == .global
}

fn test_independent_context_cache_tracks_provider_changes_through_unchanged_import_alias() {
	mut vm := new()
	provider := vm.new_environment() or { panic(err.msg()) }
	consumer := vm.new_environment() or { panic(err.msg()) }
	provider_space := vm.environment_space(provider) or { panic(err.msg()) }
	consumer_space := vm.environment_space(consumer) or { panic(err.msg()) }
	first := &SyntaxTransformer{}
	second := &SyntaxTransformer{}
	vm.bind_syntax_in(provider_space, 'keyword', first) or { panic(err.msg()) }
	vm.import_bindings(consumer, provider, {
		'keyword': 'alias'
	}) or { panic(err.msg()) }
	before := review_global_snapshot(mut vm, consumer_space)
	vm.bind_syntax_in(provider_space, 'keyword', second) or { panic(err.msg()) }
	after := review_global_snapshot(mut vm, consumer_space)
	assert voidptr(before.binding('alias').transformer) == voidptr(first)
	assert voidptr(after.binding('alias').transformer) == voidptr(second)
	assert voidptr(after.binding('alias').namespace) == voidptr(provider_space)
	vm.define_in(provider, 'keyword', integer(42)) or { panic(err.msg()) }
	variable := review_global_snapshot(mut vm, consumer_space)
	assert variable.binding('alias').kind == .global
	assert variable.binding('alias').global_slot == provider_space.bindings['keyword']
	assert voidptr(before.binding('alias').transformer) == voidptr(first)
}

fn test_independent_context_cache_invalidates_same_slot_import_permissions_without_changing_identity() {
	mut vm := new()
	root := vm.interaction_environment() or { panic(err.msg()) }
	relay := vm.new_environment() or { panic(err.msg()) }
	vm.import_bindings(relay, root, {
		'+': 'plus-source'
	}) or { panic(err.msg()) }
	before := review_global_snapshot(mut vm, unsafe { nil })
	original := before.binding('+')
	assert original.assignable
	vm.import_bindings(root, relay, {
		'plus-source': '+'
	}) or { panic(err.msg()) }
	after := review_global_snapshot(mut vm, unsafe { nil })
	current := after.binding('+')
	assert same_syntax_binding(original, current)
	assert original.global_slot == current.global_slot
	assert !current.assignable
	assert before.binding('+').assignable
}

fn test_independent_context_cache_reentrant_native_eval_updates_provider_resolution() {
	mut vm := new()
	provider := vm.new_environment() or { panic(err.msg()) }
	consumer := vm.new_environment() or { panic(err.msg()) }
	vm.eval_in('(define-syntax keyword (syntax-rules () ((_ ) 1)))', provider) or { panic(err.msg()) }
	vm.import_bindings(consumer, provider, {
		'keyword': 'alias'
	}) or { panic(err.msg()) }
	vm.register('replace-provider', fn (mut inner VM, args []Value) !Value {
		return inner.eval_in('(define-syntax keyword (syntax-rules () ((_ ) 2)))', args[0])
	}) or { panic(err.msg()) }
	consumer_space := vm.environment_space(consumer) or { panic(err.msg()) }
	before := review_global_snapshot(mut vm, consumer_space)
	assert (vm.eval_in('(alias)', consumer) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 1
	callback := vm.lookup('replace-provider') or { panic(err.msg()) }
	vm.call(callback, [provider]) or { panic(err.msg()) }
	after := review_global_snapshot(mut vm, consumer_space)
	assert voidptr(before.binding('alias').transformer) != voidptr(after.binding('alias').transformer)
	assert (vm.eval_in('(alias)', consumer) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 2
	assert vm.active.len == 0
}

fn test_independent_context_cache_keeps_private_alias_and_staged_global_overlays_per_code() {
	mut vm := new()
	_ := review_global_snapshot(mut vm, unsafe { nil })
	mut left_code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), unsafe { nil }, '')
	mut right_code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), unsafe { nil }, '')
	left := left_code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'left-origin', global_slot: 7 } }) or { panic(err.msg()) }
	right := right_code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'right-origin', global_slot: 8 } }) or { panic(err.msg()) }
	mut left_generated := left_code.syntax_arena()
	left_generated.globals['staged-only'] = SyntaxBinding{ kind: .global, name: 'staged-only', global_slot: 9 }
	mut left_builder := Builder{ code: left_code, function: &Function{ code: left_code } }
	mut right_builder := Builder{ code: right_code, function: &Function{ code: right_code } }
	left_context := left_builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	right_context := right_builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	assert left_context.binding(left).global_slot == 7
	assert right_context.binding(right).global_slot == 8
	assert right_context.binding(left).unbound
	assert left_context.binding(right).unbound
	assert left_context.binding('staged-only').global_slot == 9
	assert right_context.binding('staged-only').unbound
	clean := review_global_snapshot(mut vm, unsafe { nil })
	assert clean.binding(left).unbound && clean.binding(right).unbound
	assert clean.binding('staged-only').unbound
}

fn test_independent_context_cache_same_code_observes_first_root_and_namespace_syntax_table_installation() {
	for namespaced in [false, true] {
		mut vm := new()
		space := if namespaced {
			vm.environment_space(vm.new_environment() or { panic(err.msg()) }) or { panic(err.msg()) }
		} else {
			unsafe { &Namespace(nil) }
		}
		mut builder := review_cache_builder(mut vm, space)
		assert isnil(builder.code.syntax_base)
		review_assert_same_code_cache_hit(mut builder)
		before := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
		transformer := &SyntaxTransformer{}
		vm.bind_syntax_in(space, 'first-syntax-keyword', transformer) or { panic(err.msg()) }
		after := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
		assert before.binding('first-syntax-keyword').unbound
		assert after.binding('first-syntax-keyword').kind == .transformer
		assert voidptr(after.binding('first-syntax-keyword').transformer) == voidptr(transformer)
		builder.code.release_compile_borrows()
	}
}

fn test_independent_context_cache_transient_arena_does_not_become_a_vm_lifetime_root() {
	mut vm := new()
	vm.eval('(define-syntax pass (lambda (stx) (syntax-case stx () ((_ e) (syntax e))))) (pass 1)') or { panic(err.msg()) }
	// Initialize the existing VM-owned domain before the transient allocator.
	assert !isnil(vm.owner.syntax_domain)
	vm.define('invalidate-before-transient-eval', integer(1)) or { panic(err.msg()) }
	mut transient := arena.new(chunk_size: 1048576)
	transient.push()
	value := vm.eval('(pass 42)') or { panic(err.msg()) }
	assert value.as_integer() or { panic(err.msg()) } == 42
	transient.pop()
	transient.free()
	gc_collect()
	assert (vm.eval('(pass 43)') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 43
	assert vm.active.len == 0
}

fn test_independent_context_cache_same_code_refreshes_revisions_and_per_input_overlays() {
	mut vm := new()
	first := &SyntaxTransformer{}
	second := &SyntaxTransformer{}
	vm.bind_syntax('tracked-keyword', first)
	mut code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), unsafe { nil }, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	before := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	vm.bind_syntax('tracked-keyword', second)
	after := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	assert voidptr(before.binding('tracked-keyword').transformer) == voidptr(first)
	assert voidptr(after.binding('tracked-keyword').transformer) == voidptr(second)
	alias := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'private-origin', global_slot: 7 } }) or { panic(err.msg()) }
	mut generated := code.syntax_arena()
	generated.globals['new-staged-name'] = SyntaxBinding{ kind: .global, name: 'new-staged-name', global_slot: 8 }
	overlay := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	assert overlay.binding(alias).global_slot == 7
	assert overlay.binding('new-staged-name').global_slot == 8
	assert before.binding(alias).unbound && after.binding(alias).unbound
	assert before.binding('new-staged-name').unbound && after.binding('new-staged-name').unbound
	code.release_compile_borrows()
	// Published maps remain valid after the Code's cache/borrow references are cleared.
	assert overlay.binding(alias).global_slot == 7
	assert voidptr(before.binding('tracked-keyword').transformer) == voidptr(first)
}
