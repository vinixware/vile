module scheme

fn utility_text(source string) string {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_list_helpers_match_the_selected_report_examples() {
	for source, expected in {
		"(find even? '(3 1 4 1 5 9))":                                              '4'
		"(find even? '(3 1 5 1 5 9))":                                              '#f'
		"(for-all (lambda (n) (and (even? n) n)) '(2 4 14))":                       '14'
		"(for-all < '(1 2 3) '(2 3 4))":                                            '#t'
		"(for-all < '(1 2 4) '(2 3 4))":                                            '#f'
		"(exists (lambda (n) (and (even? n) n)) '(2 1 4 14))":                      '2'
		"(exists > '(1 2 3) '(2 3 4))":                                             '#f'
		"(filter even? '(3 1 4 1 5 9 2 6))":                                        '(4 2 6)'
		"(call-with-values (lambda () (partition even? '(3 1 4 1 5 9 2 6))) list)": '((4 2 6) (3 1 1 5 9))'
		"(fold-left + 0 '(1 2 3 4 5))":                                             '15'
		"(fold-left (lambda (a e) (cons e a)) '() '(1 2 3 4 5))":                   '(5 4 3 2 1)'
		"(fold-left cons '(q) '(a b c))":                                           '((((q) . a) . b) . c)'
		"(fold-left + 0 '(1 2 3) '(4 5 6))":                                        '21'
		"(fold-right cons '(q) '(a b c))":                                          '(a b c q)'
		"(fold-right - 0 '(1 2 3))":                                                '2'
		"(fold-right + 0 '(1 2 3) '(4 5 6))":                                       '21'
		"(remp even? '(3 1 4 1 5 9 2 6 5))":                                        '(3 1 1 5 9 5)'
		"(remove '(1) '((1) (2) (1) (3)))":                                         '((2) (3))'
		"(remv 1 '(3 1 4 1 5 9 2 6 5))":                                            '(3 4 5 9 2 6 5)'
		"(remq 'foo '(bar foo baz))":                                               '(bar baz)'
		"(memp even? '(3 1 4 1 5 9 2 6 5))":                                        '(4 1 5 9 2 6 5)'
		"(assp even? '((3 a) (1 b) (4 c)))":                                        '(4 c)'
		"(cons* 1 2 '(3 4 5))":                                                     '(1 2 3 4 5)'
		'(cons* 1 2 3)':                                                            '(1 2 . 3)'
		'(cons* 1)':                                                                '1'
		"(for-all + '() '())":                                                      '#t'
		"(exists + '() '())":                                                       '#f'
		"(fold-left + 42 '())":                                                     '42'
		"(fold-right + 42 '())":                                                    '42'
	} {
		assert utility_text(source) == expected, source
	}
}

fn test_short_circuit_helpers_do_not_validate_unused_tails() {
	for source, expected in {
		"(find even? '(2 . invalid))":                       '2'
		"(memp even? '(2 . invalid))":                       '(2 . invalid)'
		"(assp even? '((2 . yes) . invalid))":               '(2 . yes)'
		"(for-all even? '(3 . invalid))":                    '#f'
		"(exists even? '(2 . invalid))":                     '#t'
		"(for-all < '(2 . invalid) '(1 . invalid))":         '#f'
		"(exists < '(1 . invalid) '(2 . invalid))":          '#t'
		"(member 1 '(1 . invalid))":                         '(1 . invalid)'
		"(member 1 '(1 . invalid) =)":                       '(1 . invalid)'
		"(assq 'x '((x . yes) . invalid))":                  '(x . yes)'
		"(assoc 'x '((x . yes) . invalid) eq?)":             '(x . yes)'
		'(define x (list 2)) (set-cdr! x x) (find even? x)': '2'
	} {
		assert utility_text(source) == expected, source
	}
}

fn test_search_and_filter_keep_actual_element_and_tail_identities() {
	assert utility_text('(define x (list 1 2 3)) (define y (memp even? x))
		(list (eq? y (cdr x)) (eq? (find even? x) (car y)))') == '(#t #t)'
	assert utility_text('(define x (list (list 1) (list 2)))
		(define y (filter (lambda (v) #t) x))
		(set-car! y 42) (list x y (eq? (cadr y) (cadr x)))') == '(((1) (2)) (42 (2)) #t)'
}

fn test_list_helpers_reject_invalid_inputs_without_poisoning_the_vm() {
	mut vm := new()
	for source in ['(find)', "(find 1 '())", '(cons*)', "(filter even? '(1 . bad))",
		"(find even? '(1 . bad))", "(exists even? '(1 . bad))", "(for-all even? '(2 . bad))",
		"(exists + '(1) '())", "(for-all + '() '(1))", "(fold-left + 0 '(1) '(2 3))",
		"(fold-right + 0 '(1 . bad))", "(fold-left (lambda (a b) (values)) 0 '(1))",
		"(fold-right (lambda (a b) (values 1 2)) 0 '(1))", "(filter (lambda (x) (values)) '(1))",
		"(find (lambda (x) (values 1 2)) '(1))", "(assp even? '(1))", '(remove 1 2)',
		'(define x (list 1)) (set-cdr! x x) (find even? x)',
		'(define x (list 1)) (set-cdr! x x) (exists even? x)',
		'(define x (list 1)) (set-cdr! x x) (member 2 x)',
		'(define x (list 1)) (set-cdr! x x) (member 2 x =)',
		'(define x (list 1)) (set-cdr! x x) (filter even? x)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
}

fn test_for_all_and_exists_make_proper_tail_calls_to_the_last_callback() {
	for name in ['for-all', 'exists'] {
		mut vm := new_with_options(Options{ max_steps: 0, max_frames: 3 }) or { panic(err) }
		assert vm.eval('(define (loop n)
			(if (= n 0) 42 (${name} (lambda (ignored) (loop (- n 1))) (list 1)))) (loop 100000)') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
}

fn test_list_and_sorting_libraries_are_binding_collections_in_one_dialect() {
	for origin in ['vile', 'rnrs'] {
		assert utility_text('(import (${origin} lists) (${origin} sorting))
			(list (fold-left + 0 (list-sort < (list 3 1 2))) (exists even? (list 1 2)))') == '(6 #t)'
	}
	assert utility_text('(import (prefix (vile lists) a:) (prefix (rnrs lists) b:)) (eq? a:filter b:filter)') == '#t'
	mut vm := new()
	assert write(vm.eval_alt('filter(even?,list(3,1,4,2))') or { panic(err) }) or { panic(err) } == '(4 2)'
}
