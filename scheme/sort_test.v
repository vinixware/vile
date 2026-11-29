module scheme

fn sort_text(source string) string {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_sorts_preserve_input_and_stably_order_equal_keys() {
	for source, expected in {
		"(list-sort < '(3 5 2 1))":                                                                        '(1 2 3 5)'
		"(vector-sort < '#(3 5 2 1))":                                                                     '#(1 2 3 5)'
		"(list-sort > '(3 5 2 1))":                                                                        '(5 3 2 1)'
		"(list-sort < '())":                                                                               '()'
		"(vector-sort < '#())":                                                                            '#()'
		"(list-sort < '(42))":                                                                             '(42)'
		"(vector-sort < '#(42))":                                                                          '#(42)'
		"(define x '(3 1 2)) (list (list-sort < x) x)":                                                    '((1 2 3) (3 1 2))'
		'(define x (vector 3 1 2)) (define y (vector-sort < x)) (vector-set! y 0 9) (list x y (eq? x y))': '(#(3 1 2) #(9 2 3) #f)'
		'(define x (vector 3 1 2)) (define alias x) (vector-sort! < x) (list x alias (eq? x alias))':      '(#(1 2 3) #(1 2 3) #t)'
		"(list-sort (lambda (a b) (< (car a) (car b))) '((2 a) (1 b) (2 c) (1 d)))":                       '((1 b) (1 d) (2 a) (2 c))'
		"(vector-sort (lambda (a b) (< (car a) (car b))) '#((2 a) (1 b) (2 c) (1 d)))":                    '#((1 b) (1 d) (2 a) (2 c))'
		"(list-sort (lambda (a b) (if (< a b) 42 #f)) '(3 1 2))":                                          '(1 2 3)'
	} {
		assert sort_text(source) == expected, source
	}
	assert sort_text("(define input (list (cons 2 'a) (cons 1 'b)))
		(define out (list-sort (lambda (a b) (< (car a) (car b))) input))
		(list (eq? (car out) (cadr input)) (eq? (cadr out) (car input)))") == '(#t #t)'
}

fn test_sort_small_inputs_do_not_invoke_comparators_and_mutating_form_returns_unspecified() {
	mut vm := new()
	for source in ["(list-sort (lambda (a b) (/ 1 0)) '())", "(list-sort (lambda (a b) (/ 1 0)) '(1))",
		"(vector-sort (lambda (a b) (/ 1 0)) '#())", "(vector-sort (lambda (a b) (/ 1 0)) '#(1))"] {
		vm.eval(source) or { panic(err) }
	}
	assert vm.eval('(vector-sort! < (vector 2 1))') or { panic(err) }.kind() == .unspecified
	assert vm.eval('(vector-sort! < (vector))') or { panic(err) }.kind() == .unspecified
}

fn test_sort_rejects_invalid_inputs_and_keeps_destructive_targets_unchanged_on_error() {
	mut vm := new()
	for source in ['(list-sort)', '(list-sort <)', "(list-sort < '(1) '(2))", "(list-sort 1 '())",
		"(vector-sort 1 '#())", "(list-sort < '(1 . 2))", '(list-sort < 1)', '(vector-sort < (list 1))',
		"(vector-sort! < '#(2 1))", "(vector-sort! < '#())", '(vector-sort! < 1)',
		"(list-sort (lambda (a b) (values)) '(2 1))", "(list-sort (lambda (a b) (values 1 2)) '(2 1))",
		"(list-sort (lambda (a) a) '(2 1))", '(define x (list 1)) (set-cdr! x x) (list-sort < x)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	vm.eval('(define x (vector 5 4 3 2 1))') or { panic(err) }
	if _ := vm.eval('(vector-sort! (lambda (a b) (/ 1 0)) x)') {
		assert false
	}
	assert write(vm.lookup('x') or { panic(err) }) or { panic(err) } == '#(5 4 3 2 1)'
	if _ := vm.eval('\n(vector-sort < 42)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2
		}
	}
}

fn test_sort_comparisons_share_instruction_budget_and_have_bounded_vm_frames() {
	mut limited := new_with_options(Options{ max_steps: 180 }) or { panic(err) }
	if _ := limited.eval('(list-sort < (make-list 128 1))') {
		assert false
	} else {
		assert err.msg().contains('step limit')
	}
	assert limited.active.len == 0
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 3 }) or { panic(err) }
	assert vm.eval('(define calls 0)
		(define input (let loop ((n 1024) (xs (list))) (if (= n 0) xs (loop (- n 1) (cons n xs)))))
		(define sorted (list-sort (lambda (a b) (set! calls (+ calls 1)) (< a b)) input))
		(and (= (length sorted) 1024) (= (car sorted) 1) (= (list-ref sorted 1023) 1024) (<= calls 10240))') or { panic(err) }.is_true()
	assert vm.eval_alt('vector-sort(<,[3,1,2])') or { panic(err) }.vector_items() or { panic(err) }.len == 3
}
