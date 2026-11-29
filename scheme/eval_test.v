module scheme

import lexer
import reader

fn evaluate_text(source string) string {
	mut vm := new()
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn runtime_failure(mut vm VM, source string) EvalError {
	if value := vm.eval(source) {
		assert false, 'expected failure for ${source}; got ${value.kind()}'
	} else {
		assert err is EvalError, '${source}: ${err}'
		if err is EvalError { return err }
	}
	return EvalError{}
}

fn test_literals_and_scheme_truth() {
	for source, expected in {
		'42':                '42'
		'-7':                '-7'
		'#t':                '#t'
		'#F':                '#f'
		'"λ😀"':             '"λ😀"'
		r'#\space':          r'#\space'
		r'#\newline':        r'#\newline'
		r'#\λ':              r'#\λ'
		"'HELLO":            'hello'
		"'()":               '()'
		"'(A . B)":          '(a . b)'
		"'#(A 1 #t)":        '#(a 1 #t)'
		'(if #f 1 2)':       '2'
		"(if '() 1 2)":      '1'
		'(if 0 1 2)':        '1'
		'(if "" 1 2)':       '1'
		'(if #t 1 unknown)': '1'
		'(if #f unknown 2)': '2'
		'(not #f)':          '#t'
		"(not '())":         '#f'
		'(if #f 1)':         '#<unspecified>'
		'(begin)':           '#<unspecified>'
	} {
		assert evaluate_text(source) == expected, source
	}
	assert evaluate_text('; only a comment') == '#<unspecified>'
}

fn test_basic_arithmetic_and_exact_rationals() {
	for source, expected in {
		'(+ 3 (* 2 4))':                                   '11'
		'(+)':                                             '0'
		'(*)':                                             '1'
		'(- 7)':                                           '-7'
		'(- 10 2 3)':                                      '5'
		'(/ 2)':                                           '1/2'
		'(/ 8 2)':                                         '4'
		'(/ 3 2)':                                         '3/2'
		'(/ 3 -2)':                                        '-3/2'
		'(/ -3 -2)':                                       '3/2'
		'2/4':                                             '1/2'
		'(+ 1/2 1/3)':                                     '5/6'
		'(- 1/2 1/3)':                                     '1/6'
		'(* 2/3 3/4)':                                     '1/2'
		'(/ 2/3 4/5)':                                     '5/6'
		'(= 2/4 1/2)':                                     '#t'
		'(< -2/3 -1/2)':                                   '#t'
		'(> 9007199254740993 9007199254740992)':           '#t'
		'(< 9223372036854775806/9223372036854775807 1)':   '#t'
		'(< -1 -9223372036854775806/9223372036854775807)': '#t'
		'(= 1 1 1)':                                       '#t'
		'(< 1 3 2)':                                       '#f'
		'(<= 1 1 2)':                                      '#t'
		'(>= 3 3 2)':                                      '#t'
		'#xFF':                                            '255'
		'#b101':                                           '5'
		'#o17':                                            '15'
		'#e1.25':                                          '5/4'
		'#e1e2':                                           '100'
		'#e.5':                                            '1/2'
		'#e-1.25':                                         '-5/4'
	} {
		assert evaluate_text(source) == expected, source
	}
	mut vm := new()
	assert vm.eval('(+ 1 2.5)') or { panic(err) }.as_real() or { panic(err) } == 3.5
	assert vm.eval('#i3/2') or { panic(err) }.kind() == .real
	assert vm.eval('1s2') or { panic(err) }.as_real() or { panic(err) } == 100.0
}

fn test_lexical_closures_and_persistent_definitions() {
	mut vm := new()
	vm.eval('(define x 10) (define (add-x y) (+ x y))') or { panic(err) }
	assert vm.eval('(let ((x 100)) (add-x 2))') or { panic(err) }.as_integer() or { panic(err) } == 12
	vm.eval('(set! x 20)') or { panic(err) }
	assert vm.eval('(add-x 2)') or { panic(err) }.as_integer() or { panic(err) } == 22
	vm.eval('(define (make-counter n) (lambda () (set! n (+ n 1)) n)) (define a (make-counter 0)) (define b (make-counter 100))') or { panic(err) }
	assert evaluate_text('((lambda (x) x) 42)') == '42'
	assert vm.eval('(a)') or { panic(err) }.as_integer() or { panic(err) } == 1
	assert vm.eval('(a)') or { panic(err) }.as_integer() or { panic(err) } == 2
	assert vm.eval('(b)') or { panic(err) }.as_integer() or { panic(err) } == 101
	gc_collect()
	assert vm.eval('(a)') or { panic(err) }.as_integer() or { panic(err) } == 3
}

fn test_variadic_lambdas_and_apply() {
	for source, expected in {
		'((lambda args args) 1 2 3)':            '(1 2 3)'
		'((lambda (a . rest) rest) 1 2 3)':      '(2 3)'
		'((lambda (a . rest) rest) 1)':          '()'
		"(apply + '(1 2 3))":                    '6'
		"(apply + 1 2 '(3 4))":                  '10'
		"(apply (lambda (x y) (* x y)) '(6 7))": '42'
		"(apply apply (list + '(1 2 3)))":       '6'
	} {
		assert evaluate_text(source) == expected, source
	}
}

fn test_binding_forms_and_internal_definitions() {
	for source, expected in {
		'(let ((x 1)) (let ((x 2) (y x)) y))':                                                                                      '1'
		'(let* ((x 1) (y (+ x 2))) y)':                                                                                             '3'
		'(let* ((x 1) (f (lambda () x)) (x 2)) (f))':                                                                               '1'
		'(let () 42)':                                                                                                              '42'
		'(let* () 42)':                                                                                                             '42'
		'(letrec () 42)':                                                                                                           '42'
		'(let loop () 42)':                                                                                                         '42'
		'(let loop ((n 10) (sum 0)) (if (= n 0) sum (loop (- n 1) (+ sum n))))':                                                    '55'
		'(letrec ((even (lambda (n) (if (= n 0) #t (odd (- n 1))))) (odd (lambda (n) (if (= n 0) #f (even (- n 1)))))) (even 30))': '#t'
		'((lambda () (define (f x) (+ x 1)) (f 41)))':                                                                              '42'
		'(define FOO 42) foo':                                                                                                      '42'
	} {
		assert evaluate_text(source) == expected, source
	}
}

fn test_short_circuit_and_cond() {
	for source, expected in {
		'(and)':                                              '#t'
		'(or)':                                               '#f'
		'(and 1 2 3)':                                        '3'
		'(or #f 0 unknown)':                                  '0'
		'(and #f unknown)':                                   '#f'
		'(cond ((= 1 2) unknown) (else 42))':                 '42'
		'(cond (#f 1))':                                      '#<unspecified>'
		'(cond ((+ 1 2)))':                                   '3'
		'(cond ((+ 1 2) => (lambda (x) (+ x 39))) (else 0))': '42'
		'(cond (#f => unknown) (else 42))':                   '42'
	} {
		assert evaluate_text(source) == expected, source
	}
}

fn test_data_primitives_and_unicode() {
	for source, expected in {
		'(car (cons 1 2))':                                         '1'
		'(cdr (cons 1 2))':                                         '2'
		"(append '(1 2) '(3) 4)":                                   '(1 2 3 . 4)'
		'(append)':                                                 '()'
		"(length '(1 2 3))":                                        '3'
		"(list? '(1 . 2))":                                         '#f'
		"(pair? '(1))":                                             '#t'
		"(equal? '(1 #(2 " + '"x"' + ")) '(1 #(2 " + '"x"' + ')))': '#t'
		"(eqv? 'A 'a)":                                             '#t'
		'(eqv? 1 1.0)':                                             '#f'
		'(eq? + +)':                                                '#t'
		'(vector-ref (vector 1 42 3) 1)':                           '42'
		'(vector-length (make-vector 3 #f))':                       '3'
		'(make-vector 3 #f)':                                       '#(#f #f #f)'
		'(string-length "λ😀")':                                    '2'
		'(string-append "λ" "😀")':                                 '"λ😀"'
		"(symbol->string 'HELLO)":                                  '"hello"'
		'(number? 1/2)':                                            '#t'
		'(integer? 3.0)':                                           '#t'
		'(integer? 3/2)':                                           '#f'
		'(exact? 3/2)':                                             '#t'
		'(exact? 3.0)':                                             '#f'
		'(procedure? (lambda () 1))':                               '#t'
	} {
		assert evaluate_text(source) == expected, source
	}
}

fn test_tail_calls_are_bounded_in_direct_mutual_and_apply_positions() {
	for body in [
		'(let loop ((n 100000) (sum 0)) (if (= n 0) sum (loop (- n 1) (+ sum 1))))',
		'(letrec ((a (lambda (n) (if (= n 0) 42 (b (- n 1))))) (b (lambda (n) (if (= n 0) 42 (a (- n 1)))))) (a 100000))',
		'(let loop ((n 100000)) (if (= n 0) 42 (apply loop (list (- n 1)))))',
	] {
		mut vm := new_with_options(Options{ max_steps: 10000000, max_frames: 16 }) or { panic(err) }
		value := vm.eval(body) or { panic(err) }
		assert value.as_integer() or { panic(err) } == if body.contains('sum') {
			i64(100000)
		} else {
			i64(42)
		}
	}
}

fn test_non_tail_recursion_and_execution_limits() {
	assert evaluate_text('(define (sum-to n) (if (= n 0) 0 (+ n (sum-to (- n 1))))) (sum-to 100)') == '5050'
	mut bounded := new_with_options(Options{ max_steps: 100, max_frames: 16 }) or { panic(err) }
	assert runtime_failure(mut bounded, '(let loop () (loop))').message.contains('step limit')
	assert bounded.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	mut frames := new_with_options(Options{ max_steps: 0, max_frames: 16 }) or { panic(err) }
	assert runtime_failure(mut frames, '(define (f n) (+ 1 (f (+ n 1)))) (f 0)').message.contains('frame limit')
}

fn test_failures_are_located_and_the_vm_remains_usable() {
	mut vm := new()
	err := runtime_failure(mut vm, '(define x 1)\n  (+ x "bad")')
	assert err.line == 2
	assert err.column == 3
	assert err.offset == 15
	for source in ['missing', '()', '(1 2)', '(if #t)', '(quote 1 2)', '(lambda (x x) x)',
		'(lambda (x . x) x)', '(lambda (1) 1)', '((lambda (x) x))', '(set! unknown 1)',
		'(let ((x 1) (x 2)) x)', '(let ((x)) x)', '(letrec ((x x)) x)', '(letrec ((x 1) (y x)) y)',
		'(cond ())', '(cond (else 1) (#t 2))', '(cond (#t =>))', '(car 1)', '(vector-ref #(1) 1)',
		"(vector-ref '#(1) -1)", "(apply + '(1 . 2))", '(+ #f 1)', '(- "x")', '(/ 1 0)', '1/0',
		',42'] {
		failure := runtime_failure(mut vm, source)
		assert failure.line > 0, source
		assert vm.eval('(+ 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
}

fn test_reader_and_lexer_errors_keep_their_types_and_prevent_evaluation() {
	mut vm := new()
	if _ := vm.eval('(define untouched 1) )') {
		assert false
	} else {
		assert err is reader.ReadError
	}
	if _ := vm.lookup('untouched') {
		assert false
	}
	if _ := vm.eval('(define lexical-untouched 1) #wat') {
		assert false
	} else {
		assert err is lexer.LexError
	}
	if _ := vm.lookup('lexical-untouched') {
		assert false
	}
	// @ is a valid identifier initial in the extended lexical grammar.
	vm.eval('(define @bad 42)') or { panic(err.msg()) }
	assert vm.eval('@bad') or { panic(err.msg()) }.whole() == 42
}

fn test_long_quoted_lists_are_not_converted_recursively() {
	mut vm := new()
	value := vm.eval("'(" + 'x '.repeat(30000) + ')') or { panic(err) }
	assert value.list_items() or { panic(err) }.len == 30000
	assert write(value) or { panic(err) }.len == 60001
}

fn test_deterministic_combinations_of_data_and_syntax_never_panic() {
	atoms := ['x', '42', '#f', '"s"', "'()", '()', 'if', 'lambda', 'quote', 'define', 'set!', 'let',
		'let*', 'letrec', 'and', 'or', 'cond', '+', 'apply']
	mut state := u32(0x5343484d)
	mut vm := new_with_options(Options{ max_steps: 1000, max_frames: 32 }) or { panic(err) }
	for _ in 0 .. 1000 {
		mut source := '('
		state = state * 1664525 + 1013904223
		count := int(state % 6)
		for i in 0 .. count {
			if i > 0 { source += ' ' }
			state = state * 1664525 + 1013904223
			source += atoms[int(state % u32(atoms.len))]
		}
		source += ')'
		if value := vm.eval(source) {
			_ := write(value) or { panic('${source}: ${err}') }
		} else {
			assert err is EvalError, '${source}: ${err}'
		}
	}
}
