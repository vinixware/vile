module scheme

fn derived_value(source string) string {
	mut vm := new()
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_case_evaluates_key_once_and_uses_eqv_independently_of_bindings() {
	for source, expected in {
		"(case (* 2 3) ((2 3 5 7) 'prime) ((1 4 6 8 9) 'composite))":                               'composite'
		"(case (car '(c d)) ((a e i o u) 'vowel) ((w y) 'semivowel) (else 'consonant))":            'consonant'
		'(case 3/2 ((1.5) 0) ((3/2) 42))':                                                          '42'
		r'(case #\x ((#\y) 0) ((#\x) 42))':                                                         '42'
		'(case #f ((#t) 0) ((#f) 42))':                                                             '42'
		'(case 1 (() 0) (else 42))':                                                                '42'
		'(let ((eqv? (lambda (a b) #f))) (case 1 ((1) 42) (else 0)))':                              '42'
		'(let ((n 0)) (list (case (begin (set! n (+ n 1)) n) ((2) 0) ((1) (+ n 40) (+ n 41))) n))': '(42 1)'
		'(list 1 (case 9 ((1) 0) (else 42)) 3)':                                                    '(1 42 3)'
		'(case 1 ((1) 42) ())':                                                                     '42'
	} {
		assert derived_value(source) == expected, source
	}
	mut vm := new()
	assert vm.eval('(case 3 ((1 2) 0))') or { panic(err) }.kind() == .unspecified
	for source in ['(case)', '(case 1)', '(case 1 ())', '(case 1 ((1)))', '(case 1 (else 0) ((1) 42))',
		'(case 1 ((1 . 2) 42))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
}

fn test_do_parallel_initializers_steps_omissions_and_result_sequence() {
	for source, expected in {
		'(do ((vec (make-vector 5)) (i 0 (+ i 1))) ((= i 5) vec) (vector-set! vec i i))':        '#(0 1 2 3 4)'
		"(let ((x '(1 3 5 7 9))) (do ((x x (cdr x)) (sum 0 (+ sum (car x)))) ((null? x) sum)))": '25'
		'(do ((x 0 y) (y 1 x) (i 0 (+ i 1))) ((= i 3) (list x y)))':                             '(1 0)'
		'(let ((x 41)) (do ((x 1 (+ x 1)) (y x)) ((= x 2) (+ x y))))':                           '43'
		'(let ((i 0)) (do () ((= i 3) i) (set! i (+ i 1))))':                                    '3'
		'(do ((i 0 (+ i 1)) (sum 0)) ((= i 4) sum) (set! sum (+ sum i)))':                       '6'
		'(let ((n 0)) (do ((i 0 (+ i 1))) ((= i 0) (set! n 40) (+ n 2)) (set! n 99)))':          '42'
		'(list 1 (do ((i 0 (+ i 1))) ((= i 42) i)) 3)':                                          '(1 42 3)'
	} {
		assert derived_value(source) == expected, source
	}
	mut vm := new()
	assert vm.eval('(do () (#t))') or { panic(err) }.kind() == .unspecified
	for source in ['(do)', '(do ())', '(do () ())', '(do ((x)) (#t))', '(do ((x 0 1 2)) (#t))',
		'(do ((x 0) (x 1)) (#t))', '(do ((1 0)) (#t))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
}

fn test_do_closures_retain_distinct_iteration_locations_and_mutation() {
	assert derived_value('(let ((saved (list)))
		(do ((i 0 (+ i 1))) ((= i 3))
		  (set! saved (cons (lambda () i) saved)))
		(list ((car saved)) ((cadr saved)) ((caddr saved))))') == '(2 1 0)'
	assert derived_value('(let ((saved (list)))
		(do ((i 0 (+ i 1))) ((= i 3))
		  (set! saved (cons (lambda () (set! i (+ i 10)) i) saved)))
		(list ((car saved)) ((car saved)) ((cadr saved)) ((caddr saved))))') == '(12 22 11 10)'
}

fn test_case_and_do_preserve_proper_tail_execution() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 2 }) or { panic(err) }
	value := vm.eval('(define (count n acc)
		(case n ((0) acc) (else (count (- n 1) (+ acc n)))))
		(count 100000 0)') or { panic(err) }
	assert value.as_integer() or { panic(err) } == 5000050000
	loop := vm.eval('(do ((i 100000 (- i 1)) (acc 0 (+ acc i))) ((= i 0) acc))') or { panic(err) }
	assert loop.as_integer() or { panic(err) } == 5000050000
}

fn test_flat_case_clauses_compile_iteratively() {
	assert derived_value('(case 42 ' + '((0) 0) '.repeat(6000) + '((42) 42))') == '42'
}
