module scheme

fn case_lambda_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_case_lambda_selects_first_matching_fixed_or_rest_clause() {
	for source, expected in {
		'((case-lambda (() 42)))':                                              '42'
		'((case-lambda ((x) x) ((x y) (+ x y))) 42)':                           '42'
		'((case-lambda ((x) x) ((x y) (+ x y))) 20 22)':                        '42'
		'((case-lambda ((x . rest) (list x rest))) 1 2 3)':                     '(1 (2 3))'
		'((case-lambda (args args)))':                                          '()'
		'((case-lambda (args args)) 1 2 3)':                                    '(1 2 3)'
		'((case-lambda (args 42) (() 0)))':                                     '42'
		'((case-lambda ((x) 42) ((y) 0)) 1)':                                   '42'
		'((case-lambda ((x . rest) 42) ((x y) 0)) 1 2)':                        '42'
		'(apply (case-lambda ((x y) (+ x y))) (list 20 22))':                   '42'
		'(procedure? (case-lambda))':                                           '#t'
		'(call-with-values (lambda () ((case-lambda (() (values 20 22))))) +)': '42'
		'((case-lambda (() missing) ((x) x)) 42)':                              '42'
	} {
		assert case_lambda_text(source) == expected, source
	}
}

fn test_case_lambda_clauses_capture_the_same_outer_locations_without_scope_shift() {
	assert case_lambda_text('(define (counter start)
		(case-lambda (() start) ((x) (set! start (+ start x)) start)))
		(define a (counter 1)) (define b (counter 10))
		(list (a) (a 2) (a) (b 4) (b) (a))') == '(1 3 3 14 14 3)'
	assert case_lambda_text('(let ((x 42))
		(((case-lambda (() (lambda () x))))))') == '42'
	assert case_lambda_text('(let ((x 42))
		((lambda () ((case-lambda (() x))))))') == '42'
	assert case_lambda_text('(let ((case-lambda +)) (case-lambda 20 22))') == '42'
	assert case_lambda_text('(define-syntax build (syntax-rules () ((_ x) (case-lambda (() x)))))
		(let ((case-lambda #f) (x 42)) ((build x)))') == '42'
}

fn test_case_lambda_errors_and_vile_frontend() {
	for source in ['((case-lambda))', '((case-lambda ((x) x)))', '(case-lambda ())',
		'(case-lambda ((x)))', '(case-lambda ((x x) x))', '(case-lambda ((1) 42))',
		'(case-lambda ((x . x) x))', '(case-lambda (x . y))'] {
		mut vm := new()
		if _ := vm.eval('\n  ${source}') {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
			if err is EvalError {
				assert err.line == 2
			}
		}
	}
	mut vm := new()
	assert vm.eval_alt('f:=case-lambda(((),42),((x,),x),((x,y),x+y))\n[f(),f(42),f(20,22)]') or { panic(err) }.vector_items() or { panic(err) }.len == 3
	assert vm.eval_alt('f(20,22)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_case_lambda_host_calls_gc_ownership_and_continuation_reentry() {
	mut vm := new()
	vm.eval('(define saved #f) (define f (let ((n 40))
		(case-lambda (() n) ((x) (+ n (call/cc (lambda (k) (set! saved k) x)))))))') or { panic(err) }
	f := vm.lookup('f') or { panic(err) }
	gc_collect()
	assert vm.call(f, [integer(2)]) or { panic(err) }.as_integer() or { panic(err) } == 42
	gc_collect()
	assert vm.call(vm.lookup('saved') or { panic(err) }, [integer(3)]) or { panic(err) }.as_integer() or { panic(err) } == 43
	assert vm.call(f, []) or { panic(err) }.as_integer() or { panic(err) } == 40
	mut other := new()
	if _ := other.call(f, []) {
		assert false
	} else {
		assert err.msg().contains('another VM')
	}
}

fn test_case_lambda_mutual_tail_calls_do_not_add_wrapper_frames() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 2 }) or { panic(err) }
	assert vm.eval('(define f (case-lambda ((n) (f n 0))
		((n acc) (if (= n 0) acc (f (- n 1) (+ n acc))))))
		(f 100000)') or { panic(err) }.as_integer() or { panic(err) } == 5000050000
}
