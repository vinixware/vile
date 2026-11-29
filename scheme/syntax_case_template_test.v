module scheme

import arena
import reader

fn case_template_fixture(pattern_source string, template_source string, input_source string) (SyntaxCaseTemplate, SyntaxCaseCaptures) {
	code := &Code{ doc: reader.read_all(pattern_source + '\n' + template_source + '\n' + input_source) or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms[..2]) or { panic(err) }
	pattern := tree.compile_case_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err) }
	data := &SyntaxObjectData{ tree: tree, owner: &Owner{}, context: builder.capture_syntax_lookup_context() or { panic(err) } }
	template := data.compile_case_template(roots[1], pattern) or { panic(err) }
	input, ids := builder.freeze_syntax_input([code.doc.forms[2]]) or { panic(err) }
	input_data := &SyntaxObjectData{ tree: input, owner: data.owner }
	matcher := SyntaxCaseMatcher{ tree: tree, pattern: &pattern, input: input_data }
	mut captures := SyntaxCaseCaptures{ pattern: &pattern, input: input_data }
	assert matcher.matches(mut captures, ids[0]) or { panic(err) }
	return template, captures
}

fn case_template_text(template &SyntaxCaseTemplate, captures &SyntaxCaseCaptures) !string {
	return write(syntax_to_datum(template.expand(captures)!)!)
}

fn test_case_templates_render_captured_fragments_lists_vectors_and_dotted_tails() {
	for row in [
		['x', 'x', '#(1 2)', '#(1 2)'],
		['(head . rest)', 'rest', '(m 1 2 . 3)', '(1 2 . 3)'],
		['(x)', '(quoted x)', '(hello)', '(quoted hello)'],
		['(x ...)', '(x ...)', '()', '()'],
		['(x ...)', '(head x ... tail)', '(1 2)', '(head 1 2 tail)'],
		['((x ...) (y ...))', '(x ... y ...)', '((1 2) (3 4 5))', '(1 2 3 4 5)'],
		['((x ...) (y ...))', '#(x ... middle y ...)', '(() (3 4))', '#(middle 3 4)'],
		['((x ...) tail)', '(x ... . tail)', '(() end)', 'end'],
		['((x ...) tail)', '(x ... . tail)', '((1 2) end)', '(1 2 . end)'],
		['((x ...) ...)', '((x ...) ...)', '((1 2) () (3))', '((1 2) () (3))'],
		['((x ...) ...)', '#(#(x ...) ...)', '((1 2) () (3))', '#(#(1 2) #() #(3))'],
		['(fixed (x ...))', '((fixed x) ...)', '(a (1 2))', '((a 1) (a 2))'],
		['((x ...) (y ...))', '((x y) ...)', '((1 2) (3 4))', '((1 3) (2 4))'],
		['(((x ...) ...) (y ...))', '(((x y) ...) ...)', '(((1 2) (3 4) (5 6)) (a b))',
			'(((1 a) (2 b)) ((3 a) (4 b)) ((5 a) (6 b)))'],
		['(y ...)', '((y (y ...)) ...)', '(a b)', '((a (a b)) (b (a b)))'],
		['_', '#(1 #t #\\space "λ😀")', '42', '#(1 #t #\\space "λ😀")'],
	] {
		template, captures := case_template_fixture(row[0], row[1], row[2])
		assert case_template_text(template, captures) or { panic('${row}: ${err}') } == row[3], '${row}'
	}
}

fn test_case_template_consecutive_ellipses_flatten_ragged_and_empty_dimensions() {
	for row in [
		['((x ...) ...)', '(x ... ...)', '((1 2) () (3))', '(1 2 3)'],
		['((x ...) ...)', '#(start x ... ... end)', '((1 2) () (3))', '#(start 1 2 3 end)'],
		['((x ...) ...)', '(x ... ...)', '()', '()'],
		['((x ...) ...)', '#(x ... ...)', '(() ())', '#()'],
		['(((x ...) ...) ...)', '(x ... ... ...)', '(((1 2) () (3)) () (() (4 5)))', '(1 2 3 4 5)'],
		['((x ...) ...)', '((x ... ...) ((x ...) ...))', '((1 2) () (3))', '((1 2 3) ((1 2) () (3)))'],
	] {
		template, captures := case_template_fixture(row[0], row[1], row[2])
		assert case_template_text(template, captures) or { panic('${row}: ${err}') } == row[3], '${row}'
	}
}

fn test_case_templates_escape_ellipsis_in_constant_and_substituted_regions() {
	for row in [
		['_', '(... (... x))', '42', '(... x)'],
		['_', '(before (... (... x)) after)', '42', '(before (... x) after)'],
		['_', '#(before (... (... x)) after)', '42', '#(before (... x) after)'],
		['x', '(... (x ...))', 'hello', '(hello ...)'],
		['x', '(before (... (x ...)) after)', 'hello', '(before (hello ...) after)'],
		['x', '#(before (... #(x ...)) after)', 'hello', '#(before #(hello ...) after)'],
	] {
		template, captures := case_template_fixture(row[0], row[1], row[2])
		assert case_template_text(template, captures) or { panic('${row}: ${err}') } == row[3], '${row}'
	}
}

fn test_case_template_preserves_capture_identity_and_constant_document_metadata() {
	template, captures := case_template_fixture('x', '(x constant tail)', '#1=(a . #1#)')
	captured := captures.value(0, []) or { panic(err) }
	result := template.expand(captures) or { panic(err) }
	assert result.tag == .pair
	assert eqv(result.pair_pointer().car, captured)
	suffix := result.pair_pointer().cdr
	assert suffix.tag == .syntax
	object := syntax_object_ref(suffix) or { panic(err) }
	assert voidptr(object.data) == voidptr(template.data)
	assert voidptr(object.data.owner) == voidptr(template.data.owner)
	assert voidptr(object.data.context) == voidptr(template.data.context)
	assert eqv(template.expand(captures) or { panic(err) }.pair_pointer().cdr, suffix)
	// Converting the inserted cyclic capture retains the original cycle.
	value := syntax_to_datum(result) or { panic(err) }
	cycle := value.pair_pointer().car
	assert eqv(cycle.pair_pointer().cdr, cycle)
}

fn test_case_template_partial_captures_are_inserted_without_wrapping_or_copying() {
	base, _ := case_template_fixture('(x y)', '#(x y x)', '(1 2)')
	matcher := SyntaxCaseMatcher{ tree: base.data.tree, pattern: base.pattern }
	kept := cons(integer(7), nil_value())
	mut captures := SyntaxCaseCaptures{ pattern: base.pattern }
	assert matcher.matches_value(list([kept, integer(9)]), mut captures) or { panic(err) }
	result := base.expand(captures) or { panic(err) }
	assert result.tag == .vector
	items := result.vector_pointer().items
	assert items.len == 3 && eqv(items[0], kept) && eqv(items[2], kept)
	assert items[1].as_integer() or { panic(err) } == 9
}

fn test_case_template_constant_and_scalar_capture_expansions_allocate_nothing() {
	for row in [['_', '(a b c)', '0'], ['_', '(... (a ...))', '0'], ['x', 'x', '#(1 2 3)']] {
		template, captures := case_template_fixture(row[0], row[1], row[2])
		mut region := arena.new(chunk_size: 1048576)
		region.push()
		before := region.used()
		a := template.expand(captures) or { panic(err) }
		b := template.expand(captures) or { panic(err) }
		assert eqv(a, b)
		assert region.used() == before
		region.pop()
		region.free()
	}
}

fn test_case_template_retains_only_constructed_pairs_and_exact_vector_storage() {
	for source in ['(x x)', '#(x x)'] {
		template, captures := case_template_fixture('x', source, '42')
		mut actual := arena.new(chunk_size: 1048576)
		actual.push()
		result := template.expand(captures) or { panic(err) }
		assert result.tag in [.pair, .vector]
		used := actual.used()
		actual.pop()
		mut expected := arena.new(chunk_size: 1048576)
		expected.push()
		if source[0] == `(` {
			mut out := ListBuilder{}
			out.push(integer(42))
			out.push(integer(42))
			_ = out.finish(nil_value())
		} else {
			_ = payload_value(.vector, &Vector{ items: []Value{len: 2} })
		}
		assert used == expected.used(), '${source}: ${used} != ${expected.used()}'
		expected.pop()
		expected.free()
		actual.free()
	}
}

fn test_case_template_rejects_rank_errors_missing_drivers_and_mismatched_widths() {
	for row in [['(x ...)', 'x'], ['((x ...) ...)', '(x ...)'], ['x', '(x ...)'],
		['x', '(literal ...)'], ['x', '...'], ['x', '(... x y)']] {
		code := &Code{ doc: reader.read_all(row[0] + '\n' + row[1]) or { panic(err) } }
		mut builder := Builder{ code: code, function: &Function{ code: code } }
		tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err) }
		pattern := tree.compile_case_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err) }
		data := &SyntaxObjectData{ tree: tree }
		if _ := data.compile_case_template(roots[1], pattern) {
			assert false, '${row}'
		} else {
			assert err is EvalError
		}
	}
	for input in ['((1 2) (3))', '(() (1))', '((1) ())'] {
		template, captures := case_template_fixture('((x ...) (y ...))', '((x y) ...)', input)
		if _ := template.expand(captures) {
			assert false
		} else {
			assert err.msg().contains('lengths do not match')
		}
	}
	template, _ := case_template_fixture('x', 'x', '42')
	_, other := case_template_fixture('x', 'x', '42')
	if _ := template.expand(other) {
		assert false
	} else {
		assert err.msg().contains('pattern mismatch')
	}
}

fn test_case_template_long_spines_and_flat_repetitions_use_bounded_native_stack() {
	for source in ['(x ...)', '#(x ...)'] {
		template, captures := case_template_fixture('(x ...)', source, '(' + '1 '.repeat(20000) + ')')
		assert case_template_text(template, captures) or { panic(err) } == (if source[0] == `#` {
			'#'
		} else {
			''
		}) + '(' + '1 '.repeat(19999) + '1)'
	}
	template, captures := case_template_fixture('x', '(' + 'a '.repeat(20000) + 'x)', '42')
	assert case_template_text(template, captures) or { panic(err) } == '(' + 'a '.repeat(20000) + '42)'
}

// Compare work retained by the renderer itself, independently of output width.
// The caller owns output while a distinct arena owns temporary render state.
fn case_template_scratch_bytes(width int) int {
	template, captures := case_template_fixture('(x ...)', '#((x) ...)', '(' + '1 '.repeat(width) + ')')
	mut output := arena.new(chunk_size: 1048576)
	output.push()
	storage := arena.new(chunk_size: 1024)
	storage.push()
	mut state := SyntaxCaseRenderState{ storage: storage }
	unsafe {
		state.indices.flags.set(.noslices)
		state.emissions.flags.set(.noslices)
	}
	storage.pop()
	result := template.render(template.shape.root, false, captures, mut state) or { panic(err) }
	assert state.depth == 0 && state.indices.len == 0
	assert result.vector_pointer().items.len == width
	retained := storage.used()
	release_frozen_syntax_scratch(storage)
	// The result must not refer to any released scratch emitter.
	for item in result.vector_pointer().items {
		assert item.tag == .pair
		assert syntax_to_datum(item.pair_pointer().car) or { panic(err) }.as_integer() or { panic(err) } == 1
	}
	output.pop()
	output.free()
	return retained
}

fn test_case_template_flat_output_width_does_not_scale_render_scratch() {
	small := case_template_scratch_bytes(10)
	large := case_template_scratch_bytes(20000)
	assert small < 4096
	// Allow allocator alignment, while ruling out per-element work retention.
	assert large <= small + 64, 'scratch grew from ${small} to ${large}'
}
