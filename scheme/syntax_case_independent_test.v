module scheme

import reader

// Private matcher regressions; authored read-only against frozen source12.
// Expected semantic results are independent of its coordinate implementation.
fn review_case_fixture(pattern_source string, input_source string, literal_names []string) (SyntaxCaseMatcher, i32, SyntaxCaseCaptures) {
	mut code := &Code{ doc: reader.read_all(pattern_source + '\n' + input_source) or { panic(err.msg()) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax([code.doc.forms[0]]) or { panic(err.msg()) }
	mut literals := map[i32]SyntaxBinding{}
	for i, info in tree.identifiers {
		if info.raw_name in literal_names { literals[i32(i)] = info.binding }
	}
	pattern := tree.compile_case_pattern(roots[0], literals) or { panic(err.msg()) }
	input, inputs := builder.freeze_syntax_input([code.doc.forms[1]]) or { panic(err.msg()) }
	data := &SyntaxObjectData{ tree: input }
	return SyntaxCaseMatcher{ tree: tree, pattern: &pattern, literals: literals, input: data }, inputs[0], SyntaxCaseCaptures{ input: data, pattern: &pattern }
}

fn review_case_variable(matcher SyntaxCaseMatcher, name string) int {
	for i, variable in matcher.pattern.variables {
		if matcher.tree.identifiers[variable.identifier].raw_name == name { return i }
	}
	panic('missing pattern variable ' + name)
}

fn review_case_integer(captures &SyntaxCaseCaptures, variable int, indices []int) i64 {
	value := captures.value(variable, indices) or { panic(err.msg()) }
	object := syntax_object_ref(value) or { panic(err.msg()) }
	return object.data.tree.values[object.data.tree.nodes[object.index].car].as_integer() or { panic(err.msg()) }
}

fn review_case_literal_match(expected SyntaxBinding, actual SyntaxBinding, owner &Owner, input_owner &Owner) bool {
	tree := &SyntaxTree{ nodes: [SyntaxTreeNode{ kind: .symbol, car: 0 }], identifiers: [SyntaxIdentifier{ name: expected.name, raw_name: expected.name, binding: expected }] }
	literals := {
		i32(0): expected
	}
	pattern := tree.compile_case_pattern(0, literals) or { panic(err.msg()) }
	input := &SyntaxObjectData{ owner: input_owner, tree: &SyntaxTree{ nodes: [SyntaxTreeNode{ kind: .symbol, car: 0 }], identifiers: [SyntaxIdentifier{ name: actual.name, raw_name: actual.name, binding: actual }] } }
	matcher := SyntaxCaseMatcher{ tree: tree, pattern: &pattern, literals: literals, owner: owner, input: input }
	mut captures := SyntaxCaseCaptures{ input: input, pattern: &pattern }
	return matcher.matches(mut captures, 0) or { panic(err.msg()) }
}

fn test_independent_case_literal_head_is_significant_and_alias_binding_can_match() {
	matcher, root, mut captures := review_case_fixture('(lit x)', '(other 42)', ['lit'])
	assert !(matcher.matches(mut captures, root) or { panic(err.msg()) })
	owner := &Owner{}
	assert review_case_literal_match(SyntaxBinding{ kind: .global, name: 'lit', global_slot: 12 }, SyntaxBinding{ kind: .global, name: 'renamed-lit', global_slot: 12 }, owner, owner)
	assert !review_case_literal_match(SyntaxBinding{ kind: .global, name: 'lit', global_slot: 12 }, SyntaxBinding{ kind: .global, name: 'lit', global_slot: 13 }, owner, owner)
}

fn test_independent_case_nested_vector_list_suffixes_keep_ragged_coordinates() {
	matcher, root, mut captures := review_case_fixture('#(head (x ... end) ... tail)', '#(9 (1 2 10) (20) (3 30) 8)', [])
	assert matcher.matches(mut captures, root) or { panic(err.msg()) }
	x := review_case_variable(matcher, 'x')
	end := review_case_variable(matcher, 'end')
	assert matcher.pattern.variables[x].depth == 2
	assert matcher.pattern.variables[end].depth == 1
	assert review_case_integer(captures, review_case_variable(matcher, 'head'), []) == 9
	assert review_case_integer(captures, review_case_variable(matcher, 'tail'), []) == 8
	assert captures.coordinates.items[syntax_capture_key(x, 0)] == 3
	for row, expected in [[1, 2], []int{}, [3]] {
		path := captures.coordinates.child_path(0, row) or { panic(err.msg()) }
		assert captures.coordinates.items[syntax_capture_key(x, path)] == expected.len
		assert review_case_integer(captures, end, [row]) == [10, 20, 30][row]
		for col, number in expected {
			assert review_case_integer(captures, x, [row, col]) == number
		}
	}
}

fn test_independent_case_zero_outer_and_all_empty_inner_dimensions() {
	for input_source in ['#()', '#(() ())'] {
		matcher, root, mut captures := review_case_fixture('#((x ...) ...)', input_source, [])
		assert matcher.matches(mut captures, root) or { panic(err.msg()) }
		x := review_case_variable(matcher, 'x')
		rows := if input_source == '#()' { 0 } else { 2 }
		assert captures.coordinates.items[syntax_capture_key(x, 0)] == rows
		for row in 0 .. rows {
			path := captures.coordinates.child_path(0, row) or { panic(err.msg()) }
			assert captures.coordinates.items[syntax_capture_key(x, path)] == 0
		}
	}
}

fn test_independent_case_dotted_repetition_reserves_suffix_and_final_tail() {
	matcher, root, mut captures := review_case_fixture('(first x ... last . rest)', '(1 2 3 4 . 5)', [])
	assert matcher.matches(mut captures, root) or { panic(err.msg()) }
	for name, number in {
		'first': 1
		'last':  4
		'rest':  5
	} {
		assert review_case_integer(captures, review_case_variable(matcher, name), []) == number
	}
	x := review_case_variable(matcher, 'x')
	assert captures.coordinates.items[syntax_capture_key(x, 0)] == 2
	for col, number in [2, 3] {
		assert review_case_integer(captures, x, [col]) == number
	}
}

fn test_independent_case_literal_bindings_respect_owners_unbound_names_and_transformers() {
	a := &Owner{}
	b := &Owner{}
	bound := SyntaxBinding{ kind: .global, name: 'v', global_slot: 8 }
	assert !review_case_literal_match(bound, bound, a, b)
	unbound := SyntaxBinding{ kind: .global, name: 'u', unbound: true }
	assert review_case_literal_match(unbound, unbound, a, b)
	assert !review_case_literal_match(unbound, SyntaxBinding{ kind: .global, name: 'U', unbound: true }, a, a)
	assert !review_case_literal_match(unbound, SyntaxBinding{ kind: .global, name: 'u', global_slot: 8 }, a, a)
	transformer := &SyntaxTransformer{}
	local := SyntaxBinding{ kind: .transformer, name: 'm', transformer: transformer }
	assert review_case_literal_match(local, local, a, a)
	assert !review_case_literal_match(local, local, a, b)
	assert !review_case_literal_match(local, SyntaxBinding{ kind: .transformer, name: 'm', transformer: &SyntaxTransformer{} }, a, a)
}

fn test_independent_case_literal_lexicals_distinguish_shadowing_and_accept_detached_identity() {
	code := &Code{ doc: reader.read_all('') or { panic(err.msg()) } }
	outer := &Function{ code: code }
	inner := &Function{ code: code }
	binding := SyntaxBinding{ kind: .lexical, name: 'lit', function: outer, slot: 0 }
	frozen := freeze_syntax_binding(binding) or { panic(err.msg()) }
	assert review_case_literal_match(frozen, binding, unsafe { nil }, unsafe { nil })
	assert !review_case_literal_match(frozen, SyntaxBinding{ kind: .lexical, name: 'lit', function: inner, slot: 0 }, unsafe { nil }, unsafe { nil })
	assert !review_case_literal_match(frozen, SyntaxBinding{ kind: .lexical, name: 'lit', function: outer, slot: 1 }, unsafe { nil }, unsafe { nil })
}

fn test_independent_case_shared_and_cyclic_subforms_are_capture_handles() {
	matcher, root, mut captures := review_case_fixture('(head . rest)', '#1=(7 . #1#)', [])
	assert matcher.matches(mut captures, root) or { panic(err.msg()) }
	rest := captures.value(review_case_variable(matcher, 'rest'), []) or { panic(err.msg()) }
	assert rest.syntax_index == root
	assert voidptr(rest.pointer()) == voidptr(matcher.input)
	vector_matcher, vector_root, mut vector_captures := review_case_fixture('#(x ... last)', '#1=#(1 #1# 2)', [])
	assert vector_matcher.matches(mut vector_captures, vector_root) or { panic(err.msg()) }
	x := review_case_variable(vector_matcher, 'x')
	assert vector_captures.coordinates.items[syntax_capture_key(x, 0)] == 2
	cycle := vector_captures.value(x, [1]) or { panic(err.msg()) }
	assert cycle.syntax_index == vector_root
	assert voidptr(cycle.pointer()) == voidptr(vector_matcher.input)
	assert review_case_integer(vector_captures, review_case_variable(vector_matcher, 'last'), []) == 2
}

fn test_independent_case_nested_repetition_detects_cycle_without_consuming_forever() {
	for pattern in ['((_ ...) ...)', '((_ ... end) ...)'] {
		matcher, root, mut captures := review_case_fixture(pattern, '(#1=(1 2 3 . #1#))', [])
		if _ := matcher.matches(mut captures, root) {
			assert false, pattern
		} else {
			assert err.msg().contains('cyclic syntax-case repetition')
		}
	}
}

fn test_independent_case_capture_document_guard_and_missing_capture_errors() {
	matcher, root, mut captures := review_case_fixture('x', '(a b)', [])
	foreign := &SyntaxObjectData{ tree: matcher.input.tree }
	mut wrong := SyntaxCaseCaptures{ input: foreign, pattern: matcher.pattern }
	if _ := matcher.matches(mut wrong, root) {
		assert false
	} else {
		assert err.msg().contains('document mismatch')
	}
	assert matcher.matches(mut captures, root) or { panic(err.msg()) }
	if _ := captures.value(1000, []) {
		assert false
	} else {
		assert err.msg().contains('invalid syntax-case capture variable')
	}
}

// A syntax-case datum pattern compares in the sense of equal?, including
// bytevector contents. This guards the equal? correction after source11.
fn test_independent_case_bytevector_datum_patterns_use_content_equality() {
	for source in ['#u8()', '#u8(0 1 127 255)'] {
		matcher, root, mut captures := review_case_fixture(source, source, [])
		assert matcher.matches(mut captures, root) or { panic(err.msg()) }, source
	}
	for input_source in ['#u8(0 2 127 255)', '#u8(0 1 127)', '#(0 1 127 255)'] {
		matcher, root, mut captures := review_case_fixture('#u8(0 1 127 255)', input_source, [])
		assert !(matcher.matches(mut captures, root) or { panic(err.msg()) }), input_source
	}
}

fn test_independent_case_value_extraction_checks_variable_specific_dimensions_and_rank() {
	matcher, root, mut captures := review_case_fixture('((x ...) (y ...))', '((1) (2 3 4))', [])
	assert matcher.matches(mut captures, root) or { panic(err.msg()) }
	x := review_case_variable(matcher, 'x')
	y := review_case_variable(matcher, 'y')
	assert review_case_integer(captures, x, [0]) == 1
	assert review_case_integer(captures, y, [2]) == 4
	// The path for index 2 exists for y, but must not become a valid x path.
	for indices in [[1], [2], [-1]] {
		if _ := captures.value(x, indices) {
			assert false
		} else {
			assert err.msg().contains('index out of range')
		}
	}
	for indices in [[]int{}, [0, 0]] {
		if _ := captures.value(x, indices) {
			assert false
		} else {
			assert err.msg().contains('rank mismatch')
		}
	}
	// Matching guards the pattern identity as well as the shared input owner.
	copied := *matcher.pattern
	mut wrong_pattern := SyntaxCaseCaptures{ input: matcher.input, pattern: &copied }
	if _ := matcher.matches(mut wrong_pattern, root) {
		assert false
	} else {
		assert err.msg().contains('document mismatch')
	}
}
