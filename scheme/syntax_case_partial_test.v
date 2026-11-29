module scheme

import arena
import reader

fn partial_case_spec(source string, literal_names []string, owner &Owner) SyntaxCaseMatcher {
	mut known := {
		'g': 7
	}
	code := &Code{ doc: reader.read_all(source) or { panic(err) }, known_globals: &known }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err) }
	mut literals := map[i32]SyntaxBinding{}
	for i, info in tree.identifiers {
		if info.raw_name in literal_names { literals[i32(i)] = info.binding }
	}
	pattern := tree.compile_case_pattern(roots[0], literals) or { panic(err) }
	return SyntaxCaseMatcher{ tree: tree, pattern: &pattern, literals: literals, owner: owner }
}

fn partial_case_template() Value {
	mut known := {
		'g': 7
	}
	code := &Code{ doc: reader.read_all('k') or { panic(err) }, known_globals: &known }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	context := builder.capture_syntax_lookup_context() or { panic(err) }
	tree, roots := builder.freeze_syntax_input(code.doc.forms) or { panic(err) }
	return wrapped_syntax(&SyntaxObjectData{ tree: tree, context: context, owner: &Owner{} }, int(roots[0])) or { panic(err) }
}

fn partial_case_wrapped(source string) Value {
	code := &Code{ doc: reader.read_all(source) or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax_input(code.doc.forms) or { panic(err) }
	return wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err) }
}

fn partial_case_variable(matcher &SyntaxCaseMatcher, name string) int {
	for i, variable in matcher.pattern.variables {
		if matcher.tree.identifiers[variable.identifier].raw_name == name { return i }
	}
	panic('missing pattern variable ' + name)
}

fn test_syntax_case_accepts_raw_atomic_inputs_and_uses_atom_content_equality() {
	for source, input in {
		'42':     integer(42)
		'#t':     boolean(true)
		'"text"': string_value('text')
	} {
		matcher := partial_case_spec(source, [], unsafe { nil })
		mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
		assert matcher.matches_value(input, mut captures) or { panic(err) }
	}
	matcher := partial_case_spec('#u8(1 2)', [], unsafe { nil })
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	mut vm := new()
	assert matcher.matches_value(vm.eval('#u8(1 2)') or { panic(err) }, mut captures) or { panic(err) }
}

fn test_syntax_case_partial_captures_preserve_raw_and_wrapped_identity_after_view_release() {
	template := partial_case_template()
	owner := (syntax_object_ref(template) or { panic(err) }).data.owner
	matcher := partial_case_spec('(head x ... last)', [], owner)
	kept := partial_case_wrapped('#1=(7 . #1#)')
	middle := vector([integer(2), kept])
	input := list([integer(1), middle, kept, integer(9)])
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert matcher.matches_value(input, mut captures) or { panic(err) }
	x := partial_case_variable(matcher, 'x')
	assert eqv(captures.value(x, [0]) or { panic(err) }, middle)
	assert eqv(captures.value(x, [1]) or { panic(err) }, kept)
	assert captures.value(partial_case_variable(matcher, 'head'), []) or { panic(err) }.as_integer() or { panic(err) } == 1
	for _ in 0 .. 20 {
		other := partial_case_spec('(_ ...)', [], owner)
		mut scratch_frame := SyntaxCaseCaptures{ pattern: other.pattern }
		assert other.matches_value(input, mut scratch_frame) or { panic(err) }
	}
	gc_collect()
	assert eqv(captures.value(x, [0]) or { panic(err) }, middle)
	assert eqv(captures.value(x, [1]) or { panic(err) }, kept)
}

fn test_syntax_case_literal_partial_identifiers_match_locations_and_check_foreign_owners() {
	template := partial_case_template()
	owner := (syntax_object_ref(template) or { panic(err) }).data.owner
	matcher := partial_case_spec('(g x)', ['g'], owner)
	identifier := datum_to_syntax(template, text_value(.symbol, 'g')) or { panic(err) }
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert matcher.matches_value(list([identifier, integer(42)]), mut captures) or { panic(err) }
	mut raw := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert !(matcher.matches_value(list([text_value(.symbol, 'g'), integer(42)]), mut raw) or { panic(err) })
	foreign_template := partial_case_template()
	foreign := datum_to_syntax(foreign_template, text_value(.symbol, 'g')) or { panic(err) }
	mut different := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert !(matcher.matches_value(list([foreign, integer(42)]), mut different) or { panic(err) })
}

fn test_syntax_case_partial_nested_repetitions_keep_empty_and_ragged_dimensions() {
	matcher := partial_case_spec('#((x ... end) ... tail)', [], unsafe { nil })
	input := vector([list([integer(1), integer(2), integer(10)]), list([integer(20)]), integer(99)])
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert matcher.matches_value(input, mut captures) or { panic(err) }
	x := partial_case_variable(matcher, 'x')
	end := partial_case_variable(matcher, 'end')
	assert captures.value(x, [0, 1]) or { panic(err) }.as_integer() or { panic(err) } == 2
	assert captures.value(end, [1]) or { panic(err) }.as_integer() or { panic(err) } == 20
	if _ := captures.value(x, [1, 0]) {
		assert false
	} else {
		assert err.msg().contains('index out of range')
	}
	assert captures.value(partial_case_variable(matcher, 'tail'), []) or { panic(err) }.as_integer() or { panic(err) } == 99
}

fn test_syntax_case_partial_cycle_guard_and_atomic_cycle_capture() {
	input := cons(integer(1), nil_value())
	mut pair := input.pair_pointer()
	pair.cdr = input
	capture := partial_case_spec('x', [], unsafe { nil })
	mut frame := SyntaxCaseCaptures{ pattern: capture.pattern }
	assert capture.matches_value(input, mut frame) or { panic(err) }
	assert eqv(frame.value(0, []) or { panic(err) }, input)
	for pattern in ['(_ ...)', '(_ ... last)'] {
		matcher := partial_case_spec(pattern, [], unsafe { nil })
		mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
		if _ := matcher.matches_value(input, mut captures) {
			assert false
		} else {
			assert err.msg().contains('cyclic syntax-case repetition')
		}
	}
}

fn test_syntax_case_fully_wrapped_entry_keeps_indexed_capture_path_and_frame_guards() {
	input := partial_case_wrapped('(1 2)')
	matcher := partial_case_spec('(x y)', [], unsafe { nil })
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	assert matcher.matches_value(input, mut captures) or { panic(err) }
	assert isnil(captures.values)
	value := captures.value(partial_case_variable(matcher, 'x'), []) or { panic(err) }
	assert value.tag == .syntax && voidptr(value.pointer()) == voidptr(input.pointer())
	if _ := matcher.matches_value(input, mut captures) {
		assert false
	} else {
		assert err.msg().contains('fresh capture frame')
	}
}

fn test_syntax_case_partial_literal_only_repetition_retains_no_match_storage() {
	matcher := partial_case_spec('(_ ...)', [], unsafe { nil })
	mut captures := SyntaxCaseCaptures{ pattern: matcher.pattern }
	input := list([]Value{len: 20000, init: integer(1)})
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	assert matcher.matches_value(input, mut captures) or { panic(err) }
	assert isnil(captures.values) && captures.coordinates.items.len == 0
	assert region.used() == before
}

fn test_syntax_case_scalar_predicates_need_no_match_storage() {
	for pattern in ['_', '42'] {
		matcher := partial_case_spec(pattern, [], unsafe { nil })
		mut frame := SyntaxCaseCaptures{ pattern: matcher.pattern }
		mut region := arena.new()
		region.push()
		before := region.used()
		for _ in 0 .. 1001 {
			assert matcher.matches_value(integer(42), mut frame) or { panic(err) }
		}
		assert region.used() == before && isnil(frame.values)
		region.pop()
		region.free()
	}
}
