module scheme

fn setter_require(ok bool, message string) {
	if !ok { panic(message) }
}

fn setter_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn test_setter_wrapper_forwards_getter_and_reuses_procedure_identity() {
	mut vm := new()
	value := setter_eval(mut vm, '(define cell 1)
	 (define getter (lambda (x) (+ cell x)))
	 (define putter (lambda (x v) (set! cell (+ x v))))
	 (define wrapped (make-procedure-with-setter getter putter))
	 (list (procedure? wrapped) (eq? (setter wrapped) putter)
	  (eq? (setter wrapped) (setter wrapped)) (wrapped 2)
	  ((setter wrapped) 3 10) (wrapped 2) cell)')
	actual := write(value) or { panic(err) }
	setter_require(actual == '(#t #t #t 3 #<unspecified> 15 13)', actual)
}

fn test_setter_wrapper_respects_arities_and_owner_boundaries() {
	mut vm := new()
	mut other := new()
	foreign := other.eval('(lambda (x) x)') or { panic(err) }
	vm.define('foreign', foreign) or { panic(err) }
	for source in ['(make-procedure-with-setter)', '(make-procedure-with-setter +)',
		'(make-procedure-with-setter + + +)', '(make-procedure-with-setter 1 +)',
		'(make-procedure-with-setter + 1)', '(make-procedure-with-setter foreign +)',
		'(make-procedure-with-setter + foreign)', '(setter)', '(setter +)', '(setter 1)'] {
		if _ := vm.eval(source) { panic('accepted invalid setter call ${source}') }
		setter_require(setter_eval(mut vm, '(+ 20 22)').whole() == 42, 'VM poisoned by ${source}')
	}
	foreign_wrapped := other.eval('(make-procedure-with-setter (lambda () 1) (lambda (v) v))') or { panic(err) }
	vm.define('foreign-wrapper', foreign_wrapped) or { panic(err) }
	if _ := vm.eval('(setter foreign-wrapper)') { panic('foreign wrapper setter escaped') }
	if _ := vm.eval('(foreign-wrapper)') { panic('foreign wrapper getter called') }
}

fn test_setter_wrapper_imports_through_r7_declarations_and_alt_calls() {
	mut vm := new()
	value := setter_eval(mut vm, '(import (prefix (vile setters) s:))
	 (define x 1) (define p (s:make-procedure-with-setter
	 (lambda () x) (lambda (v) (set! x v))))
	 (list (p) (eq? (s:setter p) (s:setter p)))')
	setter_require(write(value) or { panic(err) } == '(1 #t)', 'R7 import')
	alt := vm.eval_alt('q := make-procedure-with-setter(fn(){ 42 }, fn(v){ v })
q()') or { panic(err) }
	setter_require(alt.whole() == 42, 'alt wrapper call')
}

fn test_generalized_set_binds_the_setter_without_lexical_shadowing() {
	mut vm := new()
	result := setter_eval(mut vm, '(define cell 1)
	 (define p (make-procedure-with-setter (lambda (x) (+ cell x))
	  (lambda (x v) (set! cell (+ x v)) 999)))
	 (define assigned (let ((setter (lambda args (error "shadowed setter"))))
	  (set! (p 3) 10)))
	 (list cell (p 2) assigned)')
	setter_require(write(result) or { panic(err) } == '(13 15 #<unspecified>)',
		'generalized set! result or lexical setter lookup')
}

fn test_generalized_set_evaluates_target_arguments_and_value_once_in_order() {
	mut vm := new()
	result := setter_eval(mut vm, '(define order (quote ()))
	 (define (mark x) (set! order (cons x order)) x)
	 (define p (make-procedure-with-setter (lambda (x) x)
	  (lambda (x v) (mark (quote set)) v)))
	 (set! ((begin (mark (quote getter)) p)
	        (begin (mark (quote arg)) 1))
	       (begin (mark (quote value)) 2))
	 order')
	setter_require(write(result) or { panic(err) } == '(set value arg getter)',
		'generalized set! evaluation order')
}

fn test_generalized_set_rejects_non_settable_targets_and_recovers() {
	mut vm := new()
	for source in ['(set! (+ 1) 2)', '(set! (1) 2)', '(set! ((lambda () +)) 2)',
		'(set! (make-procedure-with-setter + +) 1 2 3)'] {
		if _ := vm.eval(source) { panic('accepted invalid generalized assignment ${source}') }
		setter_require(setter_eval(mut vm, '(+ 20 22)').whole() == 42,
			'VM poisoned by ${source}')
	}
}

fn test_generalized_set_supports_zero_and_multiple_arguments() {
	mut vm := new()
	result := setter_eval(mut vm, '(define calls 0)
	 (define p (make-procedure-with-setter (lambda args calls)
	  (lambda args (set! calls (+ calls (length args))) (quote ignored))))
	 (set! (p) 7)
	 (set! (p 1 2) 3)
	 (list calls (p))')
	setter_require(write(result) or { panic(err) } == '(4 4)', 'generalized setter arguments')
}

fn test_generalized_set_skips_setter_when_rhs_escapes() {
	mut vm := new()
	result := setter_eval(mut vm, '(define calls 0)
	 (define p (make-procedure-with-setter (lambda () calls)
	  (lambda (v) (set! calls (+ calls 1)))))
	 (define result (call/cc (lambda (exit)
	  (set! (p) (exit 42)) 0)))
	 (list result calls)')
	setter_require(write(result) or { panic(err) } == '(42 0)', 'escaped assignment value')
}

fn test_alt_generalized_set_calls_setter() {
	mut vm := new()
	result := vm.eval_alt('cell := 1
p := make-procedure-with-setter(fn(x){ cell + x }, fn(x,v){ cell = x + v })
p(3) = 10
cell') or { panic(err) }
	setter_require(result.whole() == 13, 'Vile syntax generalized assignment')
}
