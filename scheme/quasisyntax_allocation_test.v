module scheme

import arena
import reader

fn qs_splice_fixture(source string, width int) (SyntaxCaseTemplate, SyntaxCaseCaptures) {
	code := &Code{ doc: reader.read_all('x\n' + source + '\n(' + '1 '.repeat(width) + ')') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms[..2]) or { panic(err) }
	pattern := tree.compile_case_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err) }
	data := &SyntaxObjectData{ tree: tree, owner: &Owner{}, context: builder.capture_syntax_lookup_context() or { panic(err) } }
	input, ids := builder.freeze_syntax_input([code.doc.forms[2]]) or { panic(err) }
	input_data := &SyntaxObjectData{ tree: input, owner: data.owner }
	matcher := SyntaxCaseMatcher{ tree: tree, pattern: &pattern, input: input_data }
	mut captures := SyntaxCaseCaptures{ pattern: &pattern, input: input_data }
	assert matcher.matches(mut captures, ids[0]) or { panic(err) }

	mut splices := []bool{len: tree.identifiers.len}
	splices[pattern.variables[0].identifier] = true
	template := data.compile_case_template_with_splices(roots[1], &pattern, splices) or { panic(err) }
	return template, captures
}

fn test_quasisyntax_splice_retains_only_output_cells_or_one_exact_vector_array() {
	for source in ['(x)', '#(x)'] {
		for width in [0, 1, 20000] {
			template, captures := qs_splice_fixture(source, width)
			mut output := arena.new(chunk_size: 1048576)
			output.push()
			result := template.expand(&captures) or { panic(err) }
			used := output.used()
			if source[0] == `#` {
				assert result.tag == .vector
				assert result.vector_pointer().items.len == width
				assert result.vector_pointer().items.cap == width
			} else {
				assert syntax_spine_length(result) or { panic(err) } == width
			}
			output.pop()
			mut expected := arena.new(chunk_size: 1048576)
			expected.push()
			if source[0] == `#` {
				_ = payload_value(.vector, &Vector{ items: []Value{len: width} })
			} else {
				mut builder := ListBuilder{}
				for _ in 0 .. width { builder.push(integer(1)) }
				_ = builder.finish(nil_value())
			}
			assert used == expected.used(), '${source}/${width}: ${used} != ${expected.used()}'
			expected.pop()
			expected.free()
			output.free()
		}
	}
}

fn qs_splice_scratch(width int) int {
	template, captures := qs_splice_fixture('#(x)', width)
	mut output := arena.new(chunk_size: 1048576)
	output.push()
	mut storage := arena.new(chunk_size: 1024)
	mut state := new_syntax_case_render_state(storage)
	result := template.render(template.shape.root, false, &captures, mut state) or { panic(err) }
	assert result.vector_pointer().items.len == width
	assert state.depth == 0 && state.indices.len == 0
	used := storage.used()
	output.pop()
	storage.free()
	output.free()
	return used
}

fn test_quasisyntax_splice_render_scratch_does_not_grow_with_splice_width() {
	assert qs_splice_scratch(1) == qs_splice_scratch(20000)
}
