module scheme

import reader

fn qq_text(source string) string {
	mut vm := new()
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_quasiquote_standard_examples_and_nested_levels() {
	for source, expected in {
		'`(list ,(+ 1 2) 4)':                                                          '(list 3 4)'
		"(let ((name 'a)) `(list ,name ',name))":                                      '(list a (quote a))'
		'`(a ,(+ 1 2) ,@(list 4 5 6) b)':                                              '(a 3 4 5 6 b)'
		"`((foo ,(- 10 3)) ,@(cdr '(c)) . ,(car '(cons)))":                            '((foo 7) . cons)'
		'`#(10 5 ,(+ 1 1) ,@(list 4 3) 8)':                                            '#(10 5 2 4 3 8)'
		'`(a `(b ,(+ 1 2) ,(foo ,(+ 1 3) d) e) f)':                                    '(a (quasiquote (b (unquote (+ 1 2)) (unquote (foo 4 d)) e)) f)'
		"(let ((name1 'x) (name2 'y)) `(a `(b ,,name1 ,',name2 d) e))":                '(a (quasiquote (b (unquote x) (unquote (quote y)) d)) e)'
		'(let ((x 42)) ``(a ,,x))':                                                    '(quasiquote (a (unquote 42)))'
		'(quasiquote (list (unquote (+ 1 2)) 4))':                                     '(list 3 4)'
		'`42':                                                                         '42'
		'`()':                                                                         '()'
		'`#()':                                                                        '#()'
		'`(a b . c)':                                                                  '(a b . c)'
		'`,(+ 40 2)':                                                                  '42'
		'`(,@(list) ,@(list 1 2) ,@(list) . 3)':                                       '(1 2 . 3)'
		'`#(,@(list) ,@(list 1 2) ,@(list))':                                          '#(1 2)'
		'(let ((cons #f) (append #f) (list->vector #f)) `#(1 ,@(list 2) ,(+ 1 2)))':   '#(1 2 3)'
		'(let ((x 0)) `(,(begin (set! x (+ x 1)) x) ,(begin (set! x (+ x 1)) x) ,x))': '(1 2 2)'
	} {
		assert qq_text(source) == expected, source
	}
}

fn test_quasiquote_splices_copy_prefixes_and_share_unquoted_values() {
	for source, expected in {
		'(let ((x (list 1 2))) (let ((y `(0 ,@x 3))) (set-car! x 99) (list x y)))': '((99 2) (0 1 2 3))'
		'(let ((x (list 1 2))) (eq? (cdr `(0 . ,x)) x))':                           '#t'
		'(let ((x (list 1 2))) (eq? (car `(,x)) x))':                               '#t'
		'(let ((x (list 1 2))) (let ((y `#(,@x))) (set-car! x 99) y))':             '#(1 2)'
		'(let ((x (list 1 2))) (let ((y `(,x))) (set-car! (car y) 42) x))':         '(42 2)'
		'(let ((x 1)) (let ((y `(,x 2 3))) (set-car! y 42) y))':                    '(42 2 3)'
	} {
		assert qq_text(source) == expected, source
	}
}

fn test_quasiquote_rejects_invalid_templates_and_nonlist_splices() {
	mut vm := new()
	for source in ['(quasiquote)', '(quasiquote a b)', ',42', ',@(list 1)', '`,@(list 1)',
		'`(1 . ,@(list 2))', '`(,@1)', '`#(,@1)', '`(unquote)', '`(unquote 1 2)', '`(quasiquote 1 2)',
		'`(a (unquote-splicing))', '(let ((x (list 1))) (set-cdr! x x) `(,@x))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
	assert qq_text('(if #t 42 `(,@1))') == '42'
}

fn test_quasiquote_constants_and_static_suffixes_need_no_runtime_reconstruction() {
	code := &Code{ doc: reader.read_all('`(a b c)') or { panic(err) } }
	function := compile_program(code, code.doc.forms)
	assert function.instructions.len == 2
	assert function.instructions[0].op == .constant
	assert function.instructions[1].op == .ret
	code2 := &Code{ doc: reader.read_all('(lambda (x) `(,x a b c))') or { panic(err) } }
	function2 := compile_program(code2, code2.doc.forms).children[0]
	assert function2.instructions.len == 4
	assert function2.instructions[0].op == .local
	assert function2.instructions[1].op == .constant
	assert function2.instructions[2].op == .qq_cons
	assert function2.instructions[3].op == .ret
	code3 := &Code{ doc: reader.read_all('(lambda (x) `(' + '0 '.repeat(12000) + ',x))') or { panic(err) } }
	function3 := compile_program(code3, code3.doc.forms).children[0]
	assert function3.instructions.len == 5
	assert function3.instructions[3].op == .qq_prefix
}

fn test_quasiquote_long_flat_templates_do_not_recurse_on_the_cdr_chain() {
	mut vm := new()
	value := vm.eval('`(' + '0 '.repeat(12000) + ',42)') or { panic(err) }
	items := value.list_items() or { panic(err) }
	assert items.len == 12001
	assert items.last().as_integer() or { panic(err) } == 42
	vector_value := vm.eval('`#(' + '0 '.repeat(12000) + ',42)') or { panic(err) }
	vector_items := vector_value.vector_items() or { panic(err) }
	assert vector_items.len == 12001
	assert vector_items.last().as_integer() or { panic(err) } == 42
}
