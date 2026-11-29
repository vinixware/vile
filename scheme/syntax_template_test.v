module scheme

import reader

fn template_result(pattern_source string, template_source string, input_source string) !string {
	mut code := &Code{ doc: reader.read_all(pattern_source + '\n' + template_source + '\n' + input_source)! }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms[..2])!
	pattern := tree.compile_pattern(roots[0], map[i32]SyntaxBinding{})!
	template := tree.compile_template(roots[1], pattern)!
	input := builder.rename_syntax(code.doc.forms[2])!
	mut captures := SyntaxCaptures{}
	if !builder.match_syntax_pattern(tree, pattern, map[i32]SyntaxBinding{}, input, mut captures)! {
		return failure('test input does not match pattern')
	}
	result := builder.expand_syntax_template(tree, pattern, template, captures, code.doc.forms[2])!
	assert code.syntax_renamed(result)
	return write(code.datum(result)!)
}

fn test_syntax_templates_expand_atoms_dotted_tails_multiple_groups_and_vectors() {
	for row in [
		['(m x)', 'x', '(m #(1 2))', '#(1 2)'],
		['(m x)', '(quoted x)', '(m hello)', '(quoted hello)'],
		['(m . rest)', 'rest', '(m 1 2 . 3)', '(1 2 . 3)'],
		['(m x ...)', '(x ...)', '(m)', '()'],
		['(m x ...)', '(head x ... tail)', '(m 1 2)', '(head 1 2 tail)'],
		['(m (x ...) (y ...))', '(x ... y ...)', '(m (1 2) (3 4 5))', '(1 2 3 4 5)'],
		['(m (x ...) (y ...))', '#(x ... middle y ...)', '(m () (3 4))', '#(middle 3 4)'],
		['(m (x ...) tail)', '(x ... . tail)', '(m () end)', 'end'],
		['(m (x ...) tail)', '(x ... . tail)', '(m (1 2) end)', '(1 2 . end)'],
		['(m ((x ...) ...))', '((x ...) ...)', '(m ((1 2) () (3)))', '((1 2) () (3))'],
		['(m ((x ...) ...))', '#(#(x ...) ...)', '(m ((1 2) () (3)))', '#(#(1 2) #() #(3))'],
		['(m fixed (x ...))', '((fixed x) ...)', '(m a (1 2))', '((a 1) (a 2))'],
		['(m (x ...) (y ...))', '((x y) ...)', '(m (1 2) (3 4))', '((1 3) (2 4))'],
		['(m ((x ...) ...) (y ...))', '(((x y) ...) ...)', '(m ((1 2) (3 4) (5 6)) (a b))',
			'(((1 a) (2 b)) ((3 a) (4 b)) ((5 a) (6 b)))'],
		['(m ((x ...) ...) (y ...))', '((y ((x y) ...)) ...)', '(m ((1 2) (3 4)) (a b))',
			'((a ((1 a) (2 b))) (b ((3 a) (4 b))))'],
		['(m y ...)', '((y (y ...)) ...)', '(m a b)', '((a (a b)) (b (a b)))'],
		['(m (((x ...) ...) ...) (y ...))', '((((x y) ...) ...) ...)',
			'(m (((1 2) (3 4)) ((5 6))) (a b))', '((((1 a) (2 b)) ((3 a) (4 b))) (((5 a) (6 b))))'],
		['(m)', '#(1 #t #\\space "λ😀")', '(m)', '#(1 #t #\\space "λ😀")'],
	] {
		assert template_result(row[0], row[1], row[2]) or { panic('${row}: ${err}') } == row[3], '${row}'
	}
}

fn test_syntax_template_validation_rejects_missing_drivers_or_insufficient_ellipses() {
	for row in [
		['(m x ...)', 'x'],
		['(m x ...)', '(x)'],
		['(m x ...)', '#(x)'],
		['(m ((x ...) ...))', '(x ...)'],
		['(m x)', '(x ...)'],
		['(m x)', '(literal ...)'],
		['(m x)', '#(literal ...)'],
		['(m x ...)', '...'],
		['(m x ...)', '(... x)'],
		['(m x ...)', '#(... x)'],
		['(m x ...)', '(x ... . ...)'],
		['(m ((x ...) ...))', '(x ... ...)'],
	] {
		if _ := template_result(row[0], row[1], '(m)') {
			assert false, '${row}'
		} else {
			assert err is EvalError
			assert !err.msg().contains('test input'), '${row}: ${err}'
		}
	}
}

fn test_syntax_template_repetition_dimensions_must_agree_even_when_one_is_empty() {
	for input in ['(m (1 2) (3))', '(m () (1))', '(m (1) ())'] {
		for template in ['((x y) ...)', '#((x y) ...)'] {
			if _ := template_result('(m (x ...) (y ...))', template, input) {
				assert false
			} else {
				assert err.msg().contains('lengths do not match'), err.msg()
			}
		}
	}
	assert template_result('(m (x ...) (y ...))', '((x y) ...)', '(m () ())') or { panic(err) } == '()'
	if _ := template_result('(m ((x ...) ...) (y ...))', '(((x y) ...) ...)', '(m ((1 2) () (3)) (a b c))') {
		assert false
	} else {
		assert err.msg().contains('lengths do not match')
	}
}

fn test_template_introduced_identifiers_are_shared_within_an_expansion_and_fresh_between_expansions() {
	mut code := &Code{ doc: reader.read_all('(m x) (let ((temporary x)) (list temporary temporary)) (m temporary)') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms[..2]) or { panic(err) }
	pattern := tree.compile_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err) }
	template := tree.compile_template(roots[1], pattern) or { panic(err) }
	input := builder.rename_syntax(code.doc.forms[2]) or { panic(err) }
	mut captures := SyntaxCaptures{}
	assert builder.match_syntax_pattern(tree, pattern, map[i32]SyntaxBinding{}, input, mut captures) or { panic(err) }
	a := builder.expand_syntax_template(tree, pattern, template, captures, code.doc.forms[2]) or { panic(err) }
	b := builder.expand_syntax_template(tree, pattern, template, captures, code.doc.forms[2]) or { panic(err) }
	assert write(code.datum(a) or { panic(err) }) or { panic(err) } == '(let ((temporary temporary)) (list temporary temporary))'
	first := code.nodes(a) or { panic(err) }
	second := code.nodes(b) or { panic(err) }
	let_name := code.name(first[0]) or { panic(err) }
	assert builder.resolve_binding(let_name).kind == .keyword
	assert code.name(second[0]) or { panic(err) } != let_name
	bindings := code.nodes(first[1]) or { panic(err) }
	bound := code.nodes(bindings[0]) or { panic(err) }
	assert code.name(bound[0]) or { panic(err) } != code.name(bound[1]) or { panic(err) }
	body := code.nodes(first[2]) or { panic(err) }
	assert body[1] == body[2] && body[1] == bound[0]
	function := compile_program(code, [a])
	mut vm := new()
	vm.define('temporary', integer(42)) or { panic(err) }
	value := vm.call(procedure_value(&Procedure{ mode: .closure, owner: vm.owner, function: function }), []) or { panic(err) }
	assert write(value) or { panic(err) } == '(42 42)'
}

fn test_large_template_repetitions_expand_without_recursive_flat_list_traversal() {
	input := '(m ' + '1 '.repeat(20000) + ')'
	result := template_result('(m x ...)', '(x ...)', input) or { panic(err) }
	assert result == '(' + '1 '.repeat(19999) + '1)'
	vector_result := template_result('(m x ...)', '#(x ...)', input) or { panic(err) }
	assert vector_result == '#' + result
}
