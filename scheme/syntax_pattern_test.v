module scheme

import reader

fn pattern_matches(pattern_source string, input_source string, literal_names []string) bool {
	mut code := &Code{ doc: reader.read_all(pattern_source + '\n' + input_source) or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax([code.doc.forms[0]]) or { panic(err) }
	mut literals := map[i32]SyntaxBinding{}
	for i, identifier in tree.identifiers {
		if identifier.name in literal_names { literals[i32(i)] = identifier.binding }
	}
	pattern := tree.compile_pattern(roots[0], literals) or { panic(err) }
	mut captures := SyntaxCaptures{}
	return builder.match_syntax_pattern(tree, pattern, literals, code.doc.forms[1], mut captures) or { panic(err) }
}

fn test_syntax_patterns_match_lists_dotted_tails_vectors_and_atomic_datums() {
	for source in [
		['(m)', '(m)'],
		['(ignored x)', '(different 42)'],
		['(m . rest)', '(m 1 2 . 3)'],
		['(m (a . rest))', '(m (1 2 . 3))'],
		['(m 1)', '(m #e1.0)'],
		['(m 1.0)', '(m #i1)'],
		['(m "λ😀")', '(m "λ😀")'],
		['(m #t #\\space)', '(m #t #\\space)'],
		['(m #(x y))', '(m #(1 2))'],
		['(m #())', '(m #())'],
		['(m x ...)', '(m)'],
		['(m x ...)', '(m 1 2 3)'],
		['(m (x ...) ...)', '(m (1 2) () (3))'],
		['(m #(x ...))', '(m #(1 2 3))'],
		['(m #(head x ...))', '(m #(0))'],
		['(m _)', '(m anything)'],
		['(m _ _)', '(m anything different)'],
		['(... x)', '(m 42)'],
		['(m x ... y)', '(m 1 2 3)'],
		['(m x ... . tail)', '(m 1 2 . end)'],
		['(m (x ... y))', '(m (1 2 3))'],
		['(m #(x ... y))', '(m #(1 2 3))'],
		['(same same)', '(different 1)'],
	] {
		assert pattern_matches(source[0], source[1], []), '${source}'
	}
	for source in [
		['(m)', '(m 1)'],
		['(m x)', '(m)'],
		['(m x)', '(m 1 2)'],
		['(m (x))', '(m 1)'],
		['(m x ...)', '(m 1 . 2)'],
		['(m 1)', '(m 1.0)'],
		['(m "a")', '(m "b")'],
		['(m #t)', '(m #f)'],
		['(m #(x y))', '(m #(1))'],
		['(m #(head x ...))', '(m #())'],
		['(m #())', '(m ())'],
		['(m ())', '(m #())'],
	] {
		assert !pattern_matches(source[0], source[1], []), '${source}'
	}
}

fn test_syntax_pattern_literals_compare_bindings_and_do_not_become_variables() {
	assert pattern_matches('(m literal literal)', '(m literal literal)', ['literal'])
	assert !pattern_matches('(m literal)', '(m other)', ['literal'])
	assert !pattern_matches('(m literal)', '(m 42)', ['literal'])
	assert pattern_matches('(m literal ...)', '(m literal literal)', ['literal'])
	assert !pattern_matches('(m literal ...)', '(m literal other)', ['literal'])
	mut code := &Code{ doc: reader.read_all('(m else) (m else)') or { panic(err) } }
	function := &Function{ code: code }
	mut definition := Builder{ code: code, function: function }
	tree, roots := definition.freeze_syntax([code.doc.forms[0]]) or { panic(err) }
	mut literals := map[i32]SyntaxBinding{}
	for i, identifier in tree.identifiers {
		if identifier.name == 'else' { literals[i32(i)] = identifier.binding }
	}
	pattern := tree.compile_pattern(roots[0], literals) or { panic(err) }
	mut captures := SyntaxCaptures{}
	assert definition.match_syntax_pattern(tree, pattern, literals, code.doc.forms[1], mut captures) or { panic(err) }
	mut scope := &Scope{ function: function }
	scope.declare('else')
	mut use := Builder{ code: code, function: function, scope: scope }
	mut shadowed := SyntaxCaptures{}
	assert !use.match_syntax_pattern(tree, pattern, literals, code.doc.forms[1], mut shadowed) or { panic(err) }
}

fn test_nested_pattern_captures_record_ragged_dimensions_and_empty_repetitions() {
	mut code := &Code{ doc: reader.read_all('(m ((x ...) ...)) (m ((1 2) () (3)))') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax([code.doc.forms[0]]) or { panic(err) }
	pattern := tree.compile_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err) }
	assert pattern.variables.len == 1
	assert pattern.variables[0].depth == 2
	mut captures := SyntaxCaptures{}
	assert builder.match_syntax_pattern(tree, pattern, map[i32]SyntaxBinding{}, code.doc.forms[1], mut captures) or { panic(err) }
	assert captures.items[syntax_capture_key(0, 0)] == 3
	for row, expected in [[1, 2], []int{}, [3]] {
		outer := captures.child_path(0, row) or { panic(err) }
		assert captures.items[syntax_capture_key(0, outer)] == expected.len
		for column, number in expected {
			inner := captures.child_path(outer, column) or { panic(err) }
			node := reader.NodeId(captures.items[syntax_capture_key(0, inner)])
			assert code.datum(node) or { panic(err) }.as_integer() or { panic(err) } == number
		}
	}
}

fn test_syntax_pattern_validation_rejects_duplicate_variables_and_misplaced_ellipses() {
	for source in ['()', 'identifier', '(1 x)', '(m ...)', '(m x ... y ...)', '(m #(x ... y ...))',
		'(m x x)', '(m (x ...) x)'] {
		mut code := &Code{ doc: reader.read_all(source) or { panic(err) } }
		mut builder := Builder{ code: code, function: &Function{ code: code } }
		tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err) }
		if _ := tree.compile_pattern(roots[0], map[i32]SyntaxBinding{}) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
}

fn test_long_repetitions_match_without_temporary_input_lists_or_recursive_cdr_walks() {
	mut code := &Code{ doc: reader.read_all('(m x ...) (m ' + '1 '.repeat(10000) + ')') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax([code.doc.forms[0]]) or { panic(err) }
	pattern := tree.compile_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err) }
	mut captures := SyntaxCaptures{}
	assert builder.match_syntax_pattern(tree, pattern, map[i32]SyntaxBinding{}, code.doc.forms[1], mut captures) or { panic(err) }
	assert captures.items[syntax_capture_key(0, 0)] == 10000
	assert captures.next_path == 10000
	assert code.lists.len == 0
}

fn test_literal_only_repetitions_need_no_capture_coordinate_storage() {
	for pair in [['(m literal ...)', '(m ' + 'literal '.repeat(10000) + ')'],
		['(m #(literal ...))', '(m #(' + 'literal '.repeat(10000) + '))'],
		['(m (literal ...) ...)', '(m ' + '(literal literal) '.repeat(10000) + ')']] {
		mut code := &Code{ doc: reader.read_all(pair[0] + '\n' + pair[1]) or { panic(err) } }
		mut builder := Builder{ code: code, function: &Function{ code: code } }
		tree, roots := builder.freeze_syntax([code.doc.forms[0]]) or { panic(err) }
		mut literals := map[i32]SyntaxBinding{}
		for i, identifier in tree.identifiers {
			if identifier.name == 'literal' { literals[i32(i)] = identifier.binding }
		}
		pattern := tree.compile_pattern(roots[0], literals) or { panic(err) }
		mut captures := SyntaxCaptures{}
		assert builder.match_syntax_pattern(tree, pattern, literals, code.doc.forms[1], mut captures) or { panic(err) }
		assert captures.items.len == 0 && captures.paths.len == 0
		assert captures.next_path == 0
	}
}

fn test_syntax_rules_bytevector_constants_use_content_equality() {
	assert pattern_matches('(m #u8(1 2))', '(m #vu8(1 2))', [])
	assert pattern_matches('(m #u8())', '(m #vu8())', [])
	assert pattern_matches('(m #u8(1 2) ...)', '(m #u8(1 2) #u8(1 2))', [])
	assert !pattern_matches('(m #u8(1 2))', '(m #u8(1 3))', [])
	assert !pattern_matches('(m #u8(1 2))', '(m #u8(1))', [])
	assert !pattern_matches('(m #u8(1 2))', '(m #(1 2))', [])
}

fn test_bytevector_pattern_constants_select_the_same_rules_in_both_frontends() {
	for alt_definition in [false, true] {
		mut vm := new()
		if alt_definition {
			vm.eval_alt('define-syntax(classify,syntax-rules((),((_,#u8(1 2)),quote(same)),((_,_),quote(other))))') or { panic(err) }
		} else {
			vm.eval('(define-syntax classify (syntax-rules () ((_ #u8(1 2)) (quote same)) ((_ _) (quote other))))') or { panic(err) }
		}
		for alt_call in [false, true] {
			value := if alt_call {
				vm.eval_alt('list(classify(#u8(1 2)),classify(#vu8(1 2)),classify(#u8(1 3)),classify(#u8(1)),classify([1,2]))') or { panic(err) }
			} else {
				vm.eval('(list (classify #u8(1 2)) (classify #vu8(1 2)) (classify #u8(1 3)) (classify #u8(1)) (classify #(1 2)))') or { panic(err) }
			}
			assert write(value) or { panic(err) } == '(same same other other other)'
		}
	}
}
