module scheme

import arena
import reader

// Independent immutable private-alias snapshot oracles. Authored, not executed.
fn review_alias_builder(mut vm VM) &Builder {
	mut code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), unsafe { nil }, '')
	return &Builder{ code: code, function: &Function{ code: code } }
}

fn test_independent_alias_snapshots_revisit_binding_after_scope_boundary_changes_without_registry_growth() {
	mut vm := new()
	mut builder := review_alias_builder(mut vm)
	mark := &SyntaxWrap{ domain: &SyntaxLexicalDomain{}, mark: 1 }
	mut scratch := arena.new(chunk_size: 1024)
	key := syntax_capture_family(mark, scratch) + '/x'
	scratch.free()
	mut boundary := &Scope{ function: builder.function }
	boundary.declare(key)
	origin := &Function{ code: builder.code }
	builder.scope = boundary
	mut code := builder.code
	name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .lexical, name: 'x', function: origin, slot: 7 }, wrap: mark, capture_key: key, capture_scope: boundary, capture_slots: builder.function.slot_count }) or { panic(err.msg()) }
	first := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	mut child := &Scope{ parent: boundary, function: builder.function }
	new_slot := child.declare(key)
	builder.scope = child
	middle := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	builder.scope = boundary
	last := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	assert code.generated.aliases.len == 1
	assert first.binding(name).slot == 7
	assert middle.binding(name).slot == new_slot
	assert last.binding(name).slot == 7
	assert voidptr(first.binding(name).lexical_domain) == voidptr(last.binding(name).lexical_domain)
	assert first.binding(name).lexical_id == last.binding(name).lexical_id
	assert middle.binding(name).lexical_id != first.binding(name).lexical_id
	code.release_compile_borrows()
}

fn test_independent_alias_snapshots_preserve_transport_policy_through_same_key_a_b_a_updates() {
	mut vm := new()
	mut builder := review_alias_builder(mut vm)
	mut code := builder.code
	left := &Namespace{ writable: false }
	right := &Namespace{ writable: true }
	a := SyntaxBinding{ kind: .global, name: 'private-policy', namespace: left, global_slot: 7, assignable: false }
	b := SyntaxBinding{ kind: .global, name: 'private-policy', namespace: right, global_slot: 7, assignable: true }
	assert same_syntax_binding(a, b)
	assert !same_syntax_transport(a, b)
	name := code.identifier_alias(IdentifierAlias{ binding: a }) or { panic(err.msg()) }
	first := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	original := code.generated.aliases[name]
	code.generated.aliases[name] = IdentifierAlias{ ...original, binding: b }
	middle := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	code.generated.aliases[name] = IdentifierAlias{ ...original, binding: a }
	last := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	assert code.generated.aliases.len == 1
	assert voidptr(first.binding(name).namespace) == voidptr(left) && !first.binding(name).assignable
	assert voidptr(middle.binding(name).namespace) == voidptr(right) && middle.binding(name).assignable
	assert voidptr(last.binding(name).namespace) == voidptr(left) && !last.binding(name).assignable
	code.release_compile_borrows()
}

fn test_independent_alias_snapshots_old_versions_never_see_future_names_across_binary_carries() {
	mut vm := new()
	mut builder := review_alias_builder(mut vm)
	mut code := builder.code
	mut names := []string{}
	mut versions := []&SyntaxLookupContext{}
	versions << (builder.capture_syntax_lookup_context() or { panic(err.msg()) })
	for i in 0 .. 129 {
		name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'origin-${i}', global_slot: i + 7 } }) or { panic(err.msg()) }
		names << name
		versions << (builder.capture_syntax_lookup_context() or { panic(err.msg()) })
	}
	for version_index, context in versions {
		for i, name in names {
			if i < version_index {
				assert context.binding(name).global_slot == i + 7
			} else {
				assert context.binding(name).unbound
			}
		}
	}
	code.release_compile_borrows()
}

fn test_independent_alias_snapshots_survive_compiler_scratch_release_with_detached_rows() {
	mut vm := new()
	mut published := arena.new(chunk_size: 1048576)
	published.push()
	mut scratch := arena.new(chunk_size: 4096)
	scratch.push()
	mut code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), unsafe { nil }, '')
	function := &Function{ code: code }
	raw := 'dynamic-row-name'.clone()
	mut builder := Builder{ code: code, function: function }
	scratch.pop()
	mut published_code := code
	name := published_code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .lexical, name: raw, function: function, slot: 0 } }) or { panic(err.msg()) }
	first := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	prior := code.generated.aliases[name]
	code.generated.aliases[name] = IdentifierAlias{ ...prior, binding: SyntaxBinding{ ...prior.binding, slot: 1 } }
	second := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	published_code.release_compile_borrows()
	scratch.free()
	gc_collect()
	for i, context in [first, second] {
		actual := context.binding(name)
		assert actual.kind == .lexical && actual.slot == i
		assert isnil(actual.function)
		assert published.owns(actual.lexical_domain)
		assert published.owns(actual.name.str)
		assert actual.name == 'dynamic-row-name'
	}
	assert first.binding(name).slot == 0
	assert second.binding(name).slot == 1
	published.pop()
	published.free()
}

fn review_alias_retained_growth(width int) int {
	mut vm := new()
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	mut builder := review_alias_builder(mut vm)
	mut code := builder.code
	_ := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	before := region.used()
	for i in 0 .. width {
		_ := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'alias-origin-${i}', global_slot: i + 7 } }) or { panic(err.msg()) }
		_ := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	}
	retained := region.used() - before
	code.release_compile_borrows()
	region.pop()
	region.free()
	return retained
}

fn test_independent_alias_snapshot_retained_growth_is_below_repeated_full_flat_map_copying() {
	small := review_alias_retained_growth(128)
	large := review_alias_retained_growth(512)
	// Four times as many versions/rows can incur logarithmic forest maintenance;
	// repeated full-map copies grow quadratically. This is retained arena storage,
	// excluding one warmed global base, not a time/RSS or exact-layout assertion.
	assert large <= small * 8 + 65536, '${small} -> ${large}'
}

fn test_independent_manual_code_flat_snapshots_handle_same_size_edits_and_deletions() {
	code := &Code{ doc: reader.read_all('') or { panic(err.msg()) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	mut generated := code.syntax_arena()
	generated.aliases['manual-alias'] = IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'first-origin', global_slot: 7 } }
	first := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	generated.aliases['manual-alias'] = IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'second-origin', global_slot: 8 } }
	second := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	generated.aliases.delete('manual-alias')
	generated.aliases['replacement-alias'] = IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'third-origin', global_slot: 9 } }
	last := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	assert generated.aliases.len == 1
	assert first.binding('manual-alias').global_slot == 7
	assert second.binding('manual-alias').global_slot == 8
	assert last.binding('manual-alias').unbound
	assert last.binding('replacement-alias').global_slot == 9
	assert first.binding('replacement-alias').unbound
	assert second.binding('replacement-alias').unbound
}

fn test_independent_alias_snapshot_large_new_delta_wins_over_older_small_run() {
	mut vm := new()
	mut builder := review_alias_builder(mut vm)
	mut code := builder.code
	name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'changed-origin', global_slot: 7 } }) or { panic(err.msg()) }
	first := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	prior := code.generated.aliases[name]
	code.generated.aliases[name] = IdentifierAlias{ ...prior, binding: SyntaxBinding{ ...prior.binding, global_slot: 17 } }
	mut future := []string{}
	for i in 0 .. 32 {
		future << (code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'batch-origin-${i}', global_slot: i + 8 } }) or { panic(err.msg()) })
	}
	last := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	assert first.binding(name).global_slot == 7
	assert last.binding(name).global_slot == 17
	for i, added in future {
		assert first.binding(added).unbound
		assert last.binding(added).global_slot == i + 8
	}
	code.release_compile_borrows()
}
