module scheme

import arena
import reader

fn test_record_family_interning_keeps_distinct_prior_marks_even_in_one_context_group() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err) }, syntax_seed: 42 }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	mut state := SyntaxExpansion{ origin: reader.no_node }
	a := fresh_syntax_mark(unsafe { nil })
	b := fresh_syntax_mark(unsafe { nil })
	copy_a := &SyntaxWrap{ domain: a.domain, mark: a.mark }
	mut keys := []string{}
	for prior in [a, b, a, copy_a] {
		keys << builder.template_record_identifier(SyntaxIdentifier{ name: 'x', raw_name: 'x', binding: SyntaxBinding{ kind: .global, name: 'x', unbound: true }, wrap: prior }, 0, mut state) or { panic(err) }
	}
	assert keys[0] != keys[1]
	assert keys[0] == keys[2] && keys[0] == keys[3]
	assert !same_syntax_marks(builder.identifier_wrap(keys[0]), builder.identifier_wrap(keys[1]))
	assert same_syntax_marks(builder.identifier_wrap(keys[0]), state.transcription_wrap(copy_a))
}

fn test_record_family_interning_reuses_semantically_equal_mark_sets_in_different_orders() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	mut state := SyntaxExpansion{ origin: reader.no_node }
	a := fresh_syntax_mark(unsafe { nil })
	b := fresh_syntax_mark(unsafe { nil })
	ab := &SyntaxWrap{ domain: a.domain, mark: a.mark, parent: b }
	ba := &SyntaxWrap{ domain: b.domain, mark: b.mark, parent: a }
	assert record_wrap_key(7, ab) == record_wrap_key(7, ba)
	first := builder.template_record_identifier(SyntaxIdentifier{ name: 'x', raw_name: 'x', binding: SyntaxBinding{ kind: .global, name: 'x', unbound: true }, wrap: ab }, 7, mut state) or { panic(err) }
	second := builder.template_record_identifier(SyntaxIdentifier{ name: 'x', raw_name: 'x', binding: SyntaxBinding{ kind: .global, name: 'x', unbound: true }, wrap: ba }, 7, mut state) or { panic(err) }
	assert first == second
	assert isnil(state.wrapped_families)
}

fn test_record_wrap_family_cache_checks_collisions_and_allocates_no_repeat_lookup_storage() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	a := fresh_syntax_mark(unsafe { nil })
	b := fresh_syntax_mark(unsafe { nil })
	mut families := &RecordWrappedFamilies{}
	key := record_wrap_key(7, a)
	families.buckets[key] = [RecordWrappedFamily{7, b, 'wrong-mark'},
		RecordWrappedFamily{8, a, 'wrong-context'}]
	assert families.family(7, a) == ''
	families.keep(7, a, 'right')
	assert families.family(7, a) == 'right'
	before := region.used()
	for _ in 0 .. 1001 {
		assert families.family(7, a) == 'right'
	}
	assert region.used() == before
}

fn test_mark_history_tokens_do_not_retain_unrelated_first_parent_contexts() {
	a := fresh_syntax_mark(unsafe { nil })
	b := fresh_syntax_mark(unsafe { nil })
	mut state := SyntaxExpansion{ origin: reader.no_node }
	first := state.transcription_wrap(a)
	second := state.transcription_wrap(b)
	assert first.mark == second.mark && voidptr(first.domain) == voidptr(second.domain)
	assert voidptr(first.parent) == voidptr(a)
	assert voidptr(second.parent) == voidptr(b)
	assert !syntax_mark_present(second, a.domain, a.mark)
	// Domains contain only counters; neither result's token points at the
	// other history or its parent. An independently retained result owns only
	// its actual history and this small detached domain.
	assert first.domain.next_mark == 1
}

fn test_record_family_hash_and_lookup_treat_duplicate_marks_as_a_set() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	a := fresh_syntax_mark(unsafe { nil })
	b := fresh_syntax_mark(unsafe { nil })
	aa := &SyntaxWrap{ domain: a.domain, mark: a.mark, parent: a }
	ab := &SyntaxWrap{ domain: a.domain, mark: a.mark, parent: b }
	aab := &SyntaxWrap{ domain: a.domain, mark: a.mark, parent: ab }
	baab := &SyntaxWrap{ domain: b.domain, mark: b.mark, parent: aab }
	mut families := &RecordWrappedFamilies{}
	families.keep(7, a, 'one')
	families.keep(7, ab, 'two')
	before := region.used()
	for _ in 0 .. 1001 {
		assert same_syntax_marks(a, aa)
		assert same_syntax_marks(ab, baab)
		assert record_wrap_key(7, a) == record_wrap_key(7, aa)
		assert record_wrap_key(7, ab) == record_wrap_key(7, baab)
		assert families.family(7, aa) == 'one'
		assert families.family(7, baab) == 'two'
	}
	assert region.used() == before
}
