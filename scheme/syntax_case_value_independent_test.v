module scheme

import arena
import reader

// Independent source27 partial matcher/supplied-job oracles. Not executed here.
fn review_value_spec(source string, literals []string, owner &Owner) SyntaxCaseMatcher {
	mut known := {
		'g': 7
	}
	code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) }, known_globals: &known }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err.msg()) }
	mut bindings := map[i32]SyntaxBinding{}
	for i, info in tree.identifiers {
		if info.raw_name in literals { bindings[i32(i)] = info.binding }
	}
	pattern := tree.compile_case_pattern(roots[0], bindings) or { panic(err.msg()) }
	return SyntaxCaseMatcher{ tree: tree, pattern: &pattern, literals: bindings, owner: owner }
}

fn review_value_wrapped(source string) Value {
	code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax_input(code.doc.forms) or { panic(err.msg()) }
	return wrapped_syntax(&SyntaxObjectData{ tree: tree, owner: &Owner{} }, int(roots[0])) or { panic(err.msg()) }
}

fn review_value_identifier(binding SyntaxBinding, owner &Owner) Value {
	tree := &SyntaxTree{ nodes: [SyntaxTreeNode{ kind: .symbol, car: 0 }], identifiers: [SyntaxIdentifier{ name: binding.name, raw_name: binding.name, binding: binding }] }
	return wrapped_syntax(&SyntaxObjectData{ tree: tree, owner: owner }, 0) or { panic(err.msg()) }
}

fn review_value_variable(matcher &SyntaxCaseMatcher, name string) int {
	for i, variable in matcher.pattern.variables {
		if matcher.tree.identifiers[variable.identifier].raw_name == name { return i }
	}
	panic('missing variable ' + name)
}

fn review_value_integer(value Value) i64 {
	return syntax_to_datum(value) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) }
}

fn test_independent_value_match_streams_across_raw_and_wrapped_list_spines() {
	tail := review_value_wrapped('(2 3)')
	two := syntax_car(tail) or { panic(err.msg()) }
	three := syntax_car(syntax_cdr(tail) or { panic(err.msg()) }) or { panic(err.msg()) }
	input := cons(integer(1), tail)
	matcher := review_value_spec('(x ... last)', [], unsafe { nil })
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert matcher.matches_value(input, mut captures) or { panic(err.msg()) }
	x := review_value_variable(matcher, 'x')
	assert !isnil(captures.values) && isnil(captures.input)
	assert eqv(captures.value(x, [0]) or { panic(err.msg()) }, integer(1))
	assert eqv(captures.value(x, [1]) or { panic(err.msg()) }, two)
	assert eqv(captures.value(review_value_variable(matcher, 'last'), []) or { panic(err.msg()) }, three)
	for _ in 0 .. 40 {
		predicate := review_value_spec('(_ ...)', [], unsafe { nil })
		mut frame := SyntaxCaseCaptures{ pattern: predicate.pattern }
		assert predicate.matches_value(input, mut frame) or { panic(err.msg()) }
	}
	gc_collect()
	assert eqv(captures.value(x, [1]) or { panic(err.msg()) }, two)
}

fn test_independent_value_match_raw_capture_retains_original_mutable_graph() {
	input := cons(integer(1), nil_value())
	mut pair := input.pair_pointer()
	pair.cdr = input
	matcher := review_value_spec('whole', [], unsafe { nil })
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert matcher.matches_value(input, mut captures) or { panic(err.msg()) }
	assert eqv(captures.value(0, []) or { panic(err.msg()) }, input)
	pair.car = integer(99)
	gc_collect()
	kept := captures.value(0, []) or { panic(err.msg()) }
	assert kept.pair_pointer().car.as_integer() or { panic(err.msg()) } == 99
	assert eqv(kept, kept.pair_pointer().cdr)
}

fn test_independent_value_match_nested_wrapped_and_raw_rows_preserve_ragged_ranks() {
	matcher := review_value_spec('#((x ... end) ... tail)', [], unsafe { nil })
	first := review_value_wrapped('(1 2 10)')
	last := review_value_wrapped('(3 30)')
	input := vector([first, list([integer(20)]), last, integer(99)])
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert matcher.matches_value(input, mut captures) or { panic(err.msg()) }
	x := review_value_variable(matcher, 'x')
	end := review_value_variable(matcher, 'end')
	assert eqv(captures.value(x, [0, 0]) or { panic(err.msg()) }, syntax_car(first) or { panic(err.msg()) })
	assert review_value_integer(captures.value(x, [0, 1]) or { panic(err.msg()) }) == 2
	assert eqv(captures.value(x, [2, 0]) or { panic(err.msg()) }, syntax_car(last) or { panic(err.msg()) })
	for row, expected in [10, 20, 30] {
		assert review_value_integer(captures.value(end, [row]) or { panic(err.msg()) }) == expected
	}
	if _ := captures.value(x, [1, 0]) {
		assert false
	} else {
		assert err.msg().contains('index out of range')
	}
	assert review_value_integer(captures.value(review_value_variable(matcher, 'tail'), []) or { panic(err.msg()) }) == 99
}

fn test_independent_value_match_literal_owners_use_each_wrapped_fragment_owner() {
	a := &Owner{}
	b := &Owner{}
	matcher := review_value_spec('(g payload)', ['g'], a)
	for owner in [a, b] {
		identifier := review_value_identifier(SyntaxBinding{ kind: .global, name: 'renamed-g', global_slot: 7 }, owner)
		mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
		assert (matcher.matches_value(list([identifier, integer(42)]), mut captures) or { panic(err.msg()) }) == (voidptr(owner) == voidptr(a))
	}
	mut raw := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert !(matcher.matches_value(list([text_value(.symbol, 'g'), integer(42)]), mut raw) or { panic(err.msg()) })
	unbound := review_value_spec('#(u payload)', ['u'], a)
	foreign := review_value_identifier(SyntaxBinding{ kind: .global, name: 'u', unbound: true }, b)
	mut frame := SyntaxCaseCaptures{ pattern: unbound.pattern }
	assert unbound.matches_value(vector([foreign, integer(1)]), mut frame) or { panic(err.msg()) }
}

fn test_independent_value_match_mixed_cycle_spines_fail_and_allocator_is_restored() {
	loop := review_value_wrapped('#1=(1 2 . #1#)')
	input := cons(integer(0), loop)
	mut published := arena.new()
	published.push()
	for source in ['(_ ...)', '(_ ... last)'] {
		matcher := review_value_spec(source, [], unsafe { nil })
		mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
		if _ := matcher.matches_value(input, mut captures) {
			assert false
		} else {
			assert err.msg().contains('cyclic syntax-case repetition')
		}
		assert published.is_current()
		mut retry := SyntaxCaseCaptures{ pattern: matcher.pattern }
		assert matcher.matches_value(list([integer(1)]), mut retry) or { panic(err.msg()) }
	}
	fixed := review_value_spec('(first . rest)', [], unsafe { nil })
	mut captured := SyntaxCaseCaptures{ pattern: fixed.pattern }
	assert fixed.matches_value(input, mut captured) or { panic(err.msg()) }
	assert eqv(captured.value(review_value_variable(fixed, 'rest'), []) or { panic(err.msg()) }, loop)
	published.pop()
	published.free()
}

fn test_independent_value_match_sibling_dimensions_and_zero_width_repeats_are_safe() {
	matcher := review_value_spec('((x ...) (y ...))', [], unsafe { nil })
	input := list([review_value_wrapped('(1)'), list([integer(2), integer(3), integer(4)])])
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert matcher.matches_value(input, mut captures) or { panic(err.msg()) }
	x := review_value_variable(matcher, 'x')
	y := review_value_variable(matcher, 'y')
	assert review_value_integer(captures.value(x, [0]) or { panic(err.msg()) }) == 1
	assert review_value_integer(captures.value(y, [2]) or { panic(err.msg()) }) == 4
	if _ := captures.value(x, [2]) {
		assert false
	} else {
		assert err.msg().contains('index out of range')
	}
	empty := review_value_spec('#(x ...)', [], unsafe { nil })
	mut no_values := SyntaxCaseCaptures{ pattern: empty.pattern }
	assert empty.matches_value(vector([]Value{}), mut no_values) or { panic(err.msg()) }
	assert isnil(no_values.values)
	if _ := no_values.value(0, [0]) {
		assert false
	} else {
		assert err.msg().contains('index out of range')
	}
}

fn test_independent_value_match_fresh_frame_guard_distinguishes_pattern_and_prior_captures() {
	matcher := review_value_spec('x', [], unsafe { nil })
	other := review_value_spec('x', [], unsafe { nil })
	mut wrong := SyntaxCaseCaptures{ pattern: other.pattern }
	if _ := matcher.matches_value(integer(1), mut wrong) {
		assert false
	} else {
		assert err.msg().contains('pattern mismatch')
	}
	mut frame := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert matcher.matches_value(integer(1), mut frame) or { panic(err.msg()) }
	if _ := matcher.matches_value(review_value_wrapped('2'), mut frame) {
		assert false
	} else {
		assert err.msg().contains('fresh capture frame')
	}
	assert eqv(frame.value(0, []) or { panic(err.msg()) }, integer(1))
}

fn test_independent_value_match_supplied_conversion_jobs_release_once_and_keep_graph_values() {
	input := review_value_wrapped('#1=#(#2=(7 . #1#) #2#)')
	object := syntax_object_ref(input) or { panic(err.msg()) }
	mut output := arena.new(chunk_size: 1024 * 1024)
	output.push()
	mut jobs := new_datum_graph_jobs()
	jobs.storage.push()
	mut cache := map[reader.NodeId]Value{}
	jobs.storage.pop()
	result := materialize_datum_graph_in(object.data.tree, reader.NodeId(object.index), mut cache, false, jobs) or { panic(err.msg()) }
	// The consumed memo remains readable-empty; it is intentionally not reused.
	assert cache.len == 0 && jobs.nodes.len == 0
	assert jobs.storage.used() > 0 && !jobs.storage.is_current()
	assert output.is_current() && output.owns(result.pointer())
	assert output.owns(result.vector_pointer().items.data)
	jobs.release()
	gc_collect()
	pair := result.vector_pointer().items[0]
	assert eqv(pair, result.vector_pointer().items[1])
	assert eqv(result, pair.pair_pointer().cdr)
	assert pair.pair_pointer().car.as_integer() or { panic(err.msg()) } == 7
	assert output.is_current()
	output.pop()
	output.free()
}
