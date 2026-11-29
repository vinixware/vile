module scheme

fn receiver_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_case_receivers_get_original_key_and_only_evaluate_selected_receiver() {
	for source, expected in {
		'(case 41 ((41) => (lambda (x) (+ x 1))))':                                                                           '42'
		'(case 41 ((0) => missing) (else => (lambda (x) (+ x 1))))':                                                          '42'
		'(case 41 ((0) => missing) ((41) 42))':                                                                               '42'
		'(case 41 ((0) => missing) ((1) => missing) (else 42))':                                                              '42'
		'(case 41 ((0) => missing) ((41) => (lambda (x) (+ x 1))))':                                                          '42'
		'(let ((n 0)) (list (case (begin (set! n (+ n 1)) 41) ((41) => (begin (set! n (+ n 10)) (lambda (x) (+ x 1))))) n))': '(42 11)'
		'(let ((=> 1)) (case 1 ((1) => 42)))':                                                                                '42'
		'(let ((eqv? #f)) (case 41 ((41) => (lambda (x) (+ x 1)))))':                                                         '42'
		'(list 0 (case 41 ((0) => missing) (else => (lambda (x) (+ x 1)))) 9)':                                               '(0 42 9)'
		'(call-with-values (lambda () (case 41 ((41) => (lambda (x) (values x 1))))) +)':                                     '42'
	} {
		assert receiver_text(source) == expected, source
	}
	mut vm := new()
	assert vm.eval('(case 41 ((0) => missing))') or { panic(err) }.kind() == .unspecified
	assert vm.eval_alt('case(41,((41,),=>,fn(x){x+1}))') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_case_receiver_binding_identity_and_continuation_reentry() {
	assert receiver_text('(define-syntax select (syntax-rules () ((_ x f) (case x ((41) => f)))))
		(let ((=> #f)) (select 41 (lambda (x) (+ x 1))))') == '42'
	mut vm := new()
	assert vm.eval('(define saved #f) (+ 10 (case 41 ((41) =>
		(begin (call/cc (lambda (k) (set! saved k) #f)) (lambda (x) (+ x 1))))))') or { panic(err) }.as_integer() or { panic(err) } == 52
	gc_collect()
	assert vm.eval('(saved #t)') or { panic(err) }.as_integer() or { panic(err) } == 52
}

fn test_case_receiver_arity_errors_and_tail_calls() {
	for source in ['(case 1 ((1) =>))', '(case 1 ((1) => + 2))', '(case 1 (else =>))',
		'(case 1 (else => + 2))', '(case 1 ((1) => 42))'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 2 }) or { panic(err) }
	assert vm.eval('(define (count n) (case n ((0) 42) (else => (lambda (x) (count (- x 1))))))
		(count 100000)') or { panic(err) }.as_integer() or { panic(err) } == 42
}
