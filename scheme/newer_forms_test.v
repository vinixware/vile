module scheme

fn extension_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_when_unless_condition_once_and_ordered_selected_expressions() {
	for source, expected in {
		'(let ((n 0)) (when (begin (set! n (+ n 1)) #t) (set! n (* n 10)) (set! n (+ n 2))) n)':   '12'
		'(let ((n 0)) (unless (begin (set! n (+ n 1)) #f) (set! n (* n 10)) (set! n (+ n 2))) n)': '12'
		'(let ((n 0)) (when 0 (set! n 42)) n)':                                                    '42'
		'(let ((n 0)) (unless #f (set! n 42)) n)':                                                 '42'
		'(let ((n 42)) (when #f missing) (unless 0 missing) n)':                                   '42'
		'(call-with-values (lambda () (when #t (values 20 22))) +)':                               '42'
		'(call-with-values (lambda () (unless #f (values 20 22))) +)':                             '42'
	} {
		assert extension_text(source) == expected, source
	}
	mut vm := new()
	assert vm.eval('(when #f missing)') or { panic(err) }.kind() == .unspecified
	assert vm.eval('(unless #t missing)') or { panic(err) }.kind() == .unspecified
}

fn test_letrec_star_locations_are_recursive_but_initialization_is_sequential() {
	for source, expected in {
		'(letrec* () 42)':                                                                                                                 '42'
		'(letrec* ((x 20) (y (+ x 22))) y)':                                                                                               '42'
		'(letrec* ((f (lambda () x)) (x 42)) (f))':                                                                                        '42'
		'(letrec* ((x 1) (f (lambda () (set! x (+ x 1)) x))) (list (f) (f) x))':                                                           '(2 3 3)'
		'(let ((x 99)) (letrec* ((f (lambda () x)) (x 42)) (list (f) x)))':                                                                '(42 42)'
		'(let ((trace 0)) (letrec* ((x (begin (set! trace 1) 20)) (y (begin (set! trace (+ (* trace 10) 2)) (+ x 22)))) (list y trace)))': '(42 12)'
		'(letrec* ((even? (lambda (n) (if (= n 0) #t (odd? (- n 1))))) (odd? (lambda (n) (if (= n 0) #f (even? (- n 1)))))) (even? 100))': '#t'
		'(call-with-values (lambda () (letrec* ((x 20) (y 22)) (values x y))) +)':                                                         '42'
	} {
		assert extension_text(source) == expected, source
	}
}

fn test_newer_keywords_shadow_and_macro_templates_remain_hygienic() {
	for name in ['when', 'unless', 'letrec*'] {
		assert extension_text('(let ((${name} +)) (${name} 20 22))') == '42', name
		mut vm := new()
		vm.define(name, vm.lookup('+') or { panic(err) }) or { panic(err) }
		assert vm.eval('(${name} 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	assert extension_text('(define-syntax guarded (syntax-rules () ((_ test body) (when test body))))
		(let ((when #f) (n 0)) (guarded #t (set! n 42)) n)') == '42'
	assert extension_text('(define-syntax when (syntax-rules () ((_ x) (+ x 1)))) (when 41)') == '42'
}

fn test_newer_forms_invalid_inputs_uninitialized_locations_and_source_positions() {
	for source in ['(when)', '(when #t)', '(unless)', '(unless #f)', '(letrec*)', '(letrec* ())',
		'(letrec* ((x)) x)', '(letrec* ((x 1) (x 2)) x)', '(letrec* ((x x)) x)',
		'(letrec* ((x y) (y 42)) x)', '(when #t (define x 42))', '(unless #f (define x 42))',
		'(let ((x 99)) (letrec* ((x x)) x))'] {
		mut vm := new()
		if _ := vm.eval('\n  ${source}') {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
			if err is EvalError {
				assert err.line == 2
			}
		}
		assert vm.eval('(+ 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	// Ordinary letrec still prevents one initializer from reading another.
	mut vm := new()
	if _ := vm.eval('(letrec ((x 20) (y (+ x 22))) y)') {
		assert false
	}
}

fn test_newer_forms_tail_calls_and_vile_frontend() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 3 }) or { panic(err) }
	assert vm.eval('(define (down n) (when (> n 0) (unless #f (down (- n 1)))))
		(down 100000)') or { panic(err) }.kind() == .unspecified
	assert vm.eval('(letrec* ((loop (lambda (n acc) (if (= n 0) acc (loop (- n 1) (+ n acc))))))
		(loop 100000 0))') or { panic(err) }.as_integer() or { panic(err) } == 5000050000
	assert vm.eval_alt('n:=0\nwhen(#t,{n=20\nn=n+22})\nunless(#t,{missing})\nn') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval_alt('letrec*((x(20),y(x+22)),y)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_self_evaluating_vector_constants_are_data_and_deeply_immutable() {
	assert extension_text('#(x (+ 1 2) #(y))') == '#(x (+ 1 2) #(y))'
	assert extension_text('(vector-ref #(42) 0)') == '42'
	assert extension_text('(eval #(42) (interaction-environment))') == '#(42)'
	assert extension_text("(equal? #(1 2) '#(1 2))") == '#t'
	for source in ['(vector-set! #(1) 0 2)', '(vector-fill! #(1) 2)',
		'(set-car! (vector-ref #((1)) 0) 2)', '(string-set! (vector-ref #("x") 0) 0 #\\y)'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	mut vm := new()
	assert vm.eval_alt('#(x,+(1,2))') or { panic(err) }.kind() == .vector
	assert vm.eval_alt('v:=[1]\nv[0]=42\nv[0]') or { panic(err) }.as_integer() or { panic(err) } == 42
}
