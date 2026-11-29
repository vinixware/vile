module scheme

import reader

fn parameter_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_parameters_are_distinct_first_class_procedures_with_persistent_defaults() {
	assert parameter_text('(define p (make-parameter 20)) (define q (make-parameter 20))
		(list (procedure? p) (eq? p p) (eq? p q) (p) (q))') == '(#t #t #f 20 20)'
	mut vm := new()
	vm.eval('(define p (make-parameter 1))') or { panic(err) }
	assert vm.eval('(p 42)') or { panic(err) }.kind() == .unspecified
	gc_collect()
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 42
	parameter := vm.lookup('p') or { panic(err) }
	assert vm.call(parameter, []) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.call(parameter, [integer(43)]) or { panic(err) }.kind() == .unspecified
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 43
}

fn test_nested_parameter_bindings_restore_their_enclosing_locations() {
	assert parameter_text('(define p (make-parameter 1)) (define q (make-parameter 10))
		(list (p) (parameterize ((p 2) (q 20))
		  (list (p) (q) (parameterize ((p 3)) (list (p) (q))) (p))) (p) (q))') == '(1 (2 20 (3 20) 2) 1 10)'
	assert parameter_text('(define p (make-parameter 1))
		(list (parameterize ((p 2)) (p 3)
		  (list (parameterize ((p 4)) (p 5) (p)) (p))) (p))') == '((5 3) 1)'
	assert parameter_text('(define p (make-parameter 1))
		(parameterize (((if #t p missing) 42)) (p))') == '42'
	assert parameter_text('(define p (make-parameter 1))
		(list (parameterize ((p 2) (p 3)) (p)) (p))') == '(3 1)'
}

fn test_parameter_converters_run_once_per_new_value_without_reconverting_restored_values() {
	assert parameter_text('(define calls 0)
		(define p (make-parameter 1 (lambda (x) (set! calls (+ calls 1)) (+ x 10))))
		(define initial (p)) (p 2)
		(define result (parameterize ((p 3)) (define before (p)) (p 4) (list before (p))))
		(list initial result (p) calls)') == '(11 (13 14) 12 4)'
	assert parameter_text('(define p (make-parameter 10))
		(define q (make-parameter 2 (lambda (x) (+ x (p)))))
		(list (parameterize ((p 100) (q 3)) (list (p) (q))) (p) (q))') == '((100 13) 10 12)'
	assert parameter_text('(define p (make-parameter 10))
		(define q (make-parameter 20))
		(parameterize ((p (q)) (q (p))) (list (p) (q)))') == '(20 10)'
}

fn test_parameter_binding_expressions_are_evaluated_once_in_the_outer_context() {
	assert parameter_text('(define trace 0) (define p (make-parameter 10))
		(define q (make-parameter 20))
		(define (step digit value) (set! trace (+ (* trace 10) digit)) value)
		(list (parameterize (((step 1 p) (step 2 (q))) ((step 3 q) (step 4 (p))))
		  (list (p) (q) trace)) (p) (q) trace)') == '((20 10 1234) 10 20 1234)'
}

fn test_parameterized_closures_read_dynamic_values_and_promises_use_the_first_force_context() {
	assert parameter_text('(define p (make-parameter 1))
		(define get (parameterize ((p 2)) (lambda () (p))))
		(list (get) (parameterize ((p 42)) (get)))') == '(1 42)'
	assert parameter_text('(define p (make-parameter 1))
		(define lazy (parameterize ((p 2)) (delay-force (delay (p)))))
		(list (parameterize ((p 42)) (force lazy)) (force lazy) (p))') == '(42 42 1)'
}

fn test_parameter_bodies_support_multiple_values_definitions_and_empty_groups() {
	assert parameter_text('(define p (make-parameter 1))
		(call-with-values (lambda () (parameterize ((p 20)) (values (p) 22))) +)') == '42'
	assert parameter_text('(call-with-values (lambda () (parameterize () (values))) list)') == '()'
	assert parameter_text('(define p (make-parameter 1))
		(parameterize ((p 20)) 0 (define x (p)) (+ x 22))') == '42'
	mut vm := new()
	for source in ['(parameterize () (begin))', '(parameterize () (define x 42))',
		'(parameterize (((make-parameter 1) 2)) (define x 42))'] {
		assert vm.eval(source) or { panic(err) }.kind() == .unspecified
	}
	if _ := vm.lookup('x') {
		assert false
	}
}

fn test_tail_calls_inside_parameterized_bodies_keep_bounded_vm_frames() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 3 }) or { panic(err) }
	assert vm.eval('(define p (make-parameter 1))
		(define (loop n) (if (= n 0) (p) (loop (- n 1))))
		(parameterize ((p 42)) (loop 100000))') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(define (empty-loop n) (parameterize ()
		(if (= n 0) 42 (empty-loop (- n 1))))) (empty-loop 100000)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_parameter_errors_do_not_leak_temporary_bindings_and_later_evaluations_work() {
	mut vm := new()
	vm.eval('(define p (make-parameter 1)) (define q (make-parameter 2 (lambda (x) (/ 10 x))))') or { panic(err) }
	for source in ['(make-parameter)', '(make-parameter 1 2)', '(make-parameter 1 + +)',
		'(make-parameter (values))', '(make-parameter 1 (lambda (x) (values)))', '(p 1 2)',
		'(p (values 1 2))', '(parameterize)', '(parameterize ())', '(parameterize ((p)) 42)',
		'(parameterize ((p 1 2)) 42)', '(parameterize ((1 2)) 42)', '(parameterize ((+ 2)) 42)',
		'(parameterize ((p 42) (q 0)) (p))', '(parameterize ((p 42)) (/ 1 0))',
		'(parameterize ((p 42)) (parameterize ((q 0)) (p)))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
		assert vm.active.len == 0
		assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	vm.eval('(define bad #f) (define r (make-parameter 1 (lambda (x) (if bad (values 1 2) x)))) (set! bad #t)') or { panic(err) }
	for source in ['(r 42)', '(parameterize ((r 42)) (r))'] {
		if _ := vm.eval(source) {
			assert false
		}
		assert vm.eval('(r)') or { panic(err) }.as_integer() or { panic(err) } == 1
	}
	if _ := vm.eval('\n(parameterize ((p 42))\n  (/ 1 0))') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 3 && err.column == 3
		}
	}
}

fn test_parameters_share_both_frontends_and_keep_lexical_and_macro_hygiene() {
	mut vm := new()
	assert write(vm.eval_alt('p:=make-parameter(1,fn(x){x+10})\nr:=parameterize((p(32),),{p()})\n[r,p()]') or { panic(err) }) or { panic(err) } == '#(42 11)'
	assert parameter_text('(let ((parameterize +)) (parameterize 20 22))') == '42'
	assert parameter_text('(define parameterize +) (parameterize 20 22)') == '42'
	assert parameter_text('(define p (make-parameter 1))
		(define-syntax with-p (syntax-rules () ((_ value body) (parameterize ((p value)) body))))
		(let ((parameterize +)) (with-p 42 (p)))') == '42'
	for alt in [false, true] {
		if alt {
			if _ := vm.eval_alt('parameterize((p(42),),{') {
				assert false
			} else {
				assert err is reader.ReadError
				if err is reader.ReadError {
					assert err.incomplete
				}
			}
		} else {
			if _ := vm.eval('(parameterize ((p 42))') {
				assert false
			} else {
				assert err is reader.ReadError
				if err is reader.ReadError {
					assert err.incomplete
				}
			}
		}
	}
}
