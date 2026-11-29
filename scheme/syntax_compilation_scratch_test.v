module scheme

import reader

fn test_compiled_pattern_and_drivers_survive_later_validation_failures_and_gc() {
	mut code := &Code{ doc: reader.read_all('(m ((x ...) ...)) #(#(x ...) ...)
		(m ((1 2) () (3))) (m duplicate duplicate) (literal ...)') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err) }
	pattern := tree.compile_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err) }
	template := tree.compile_template(roots[1], pattern) or { panic(err) }
	if _ := tree.compile_pattern(roots[3], map[i32]SyntaxBinding{}) {
		assert false
	} else {
		assert err.msg().contains('duplicate'), err.msg()
	}
	if _ := tree.compile_template(roots[4], pattern) {
		assert false
	} else {
		assert err.msg().contains('repeated pattern variable'), err.msg()
	}
	gc_collect()
	input := builder.rename_syntax(code.doc.forms[2]) or { panic(err) }
	mut captures := SyntaxCaptures{}
	assert builder.match_syntax_pattern(tree, pattern, map[i32]SyntaxBinding{}, input, mut captures) or { panic(err) }
	result := builder.expand_syntax_template(tree, pattern, template, captures, code.doc.forms[2]) or { panic(err) }
	assert write(code.datum(result) or { panic(err) }) or { panic(err) } == '#(#(1 2) #() #(3))'
}

fn test_custom_multi_rule_and_local_transformers_keep_compiled_metadata_after_cleanup() {
	mut vm := new()
	vm.eval('(define-syntax choose (syntax-rules ::: (else)
		((_ else x) (quote x))
		((_ (x :::) (y :::)) (quote #((#1=#(x y) #1#) :::)))))
		(define kept (letrec-syntax ((wrap (syntax-rules ()
			((_ x ...) (lambda () (list x ...))))))
			(let-syntax ((forward (syntax-rules () ((_ x ...) (wrap x ...)))))
				(forward "retained λ😀" 42))))') or { panic(err) }
	for _ in 0 .. 3 {
		gc_collect()
		assert (vm.eval('(choose else "retained λ😀")') or { panic(err) }).text() == 'retained λ😀'
		value := vm.eval('(choose (1 2) (3 4))') or { panic(err) }
		cells := value.vector_pointer().items
		assert cells.len == 2
		for i, cell in cells {
			one := cell.pair_pointer().car
			two := cell.pair_pointer().cdr.pair_pointer().car
			assert eqv(one, two)
			assert one.vector_pointer().items[0].whole() == i + 1
			assert one.vector_pointer().items[1].whole() == i + 3
		}
		assert write(vm.eval_alt('kept()') or { panic(err) }) or { panic(err) } == '("retained λ😀" 42)'
	}
}
