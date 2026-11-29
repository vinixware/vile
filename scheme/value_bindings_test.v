module scheme

fn value_binding_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_multiple_value_bindings_distinguish_simultaneous_and_sequential_regions() {
	assert value_binding_text('(let*-values (((x) 1) ((get) (lambda () x)) ((x) 2)) (list x (get)))') == '(2 1)'
	assert value_binding_text('(let ((x 42)) (let*-values ((() (values))) x))') == '42'
	for source, expected in {
		'(let-values () 42)':                                                                                           '42'
		'(let*-values () 42)':                                                                                          '42'
		'(let-values (((x y) (values 20 22))) (+ x y))':                                                                '42'
		"(let ((a 'a) (b 'b) (x 'x) (y 'y)) (let-values (((a b) (values x y)) ((x y) (values a b))) (list a b x y)))":  '(x y a b)'
		"(let ((a 'a) (b 'b) (x 'x) (y 'y)) (let*-values (((a b) (values x y)) ((x y) (values a b))) (list a b x y)))": '(x y x y)'
		'(let*-values (((x) 20) ((x y) (values x 22))) (+ x y))':                                                       '42'
		'(let-values (((x) 42)) (define (get) x) (get))':                                                               '42'
		'(call-with-values (lambda () (let-values (((x y) (values 20 22))) (values x y))) +)':                          '42'
	} {
		assert value_binding_text(source) == expected, source
	}
}

fn test_multiple_value_formals_match_zero_single_and_rest_values() {
	for source, expected in {
		'(let-values ((() (values))) 42)':                                                                 '42'
		'(let-values ((all (values))) all)':                                                               '()'
		'(let-values ((all (values 1 2 3))) all)':                                                         '(1 2 3)'
		'(let-values (((x . rest) (values 1 2 3))) (list x rest))':                                        '(1 (2 3))'
		'(let-values (((x . rest) 42)) (list x rest))':                                                    '(42 ())'
		'(let-values ((all (values 1 2))) (set-car! all 42) all)':                                         '(42 2)'
		'(let ((call-with-values #f) (list #f) (cons #f)) (let-values (((x y) (values 20 22))) (+ x y)))': '42'
	} {
		assert value_binding_text(source) == expected, source
	}
}

fn test_define_values_persists_bindings_and_predeclares_internal_names() {
	for source, expected in {
		'(define-values (x y) (values 20 22)) (+ x y)':                               '42'
		'(define-values (x . rest) (values 1 2 3)) (list x rest)':                    '(1 (2 3))'
		'(define-values all (values 1 2 3)) all':                                     '(1 2 3)'
		'(define-values () (values)) 42':                                             '42'
		'(let () (define (get) (+ x y)) (define-values (x y) (values 20 22)) (get))': '42'
		'(let ((x 99)) (define-values (x y) (values 20 22)) (+ x y))':                '42'
		'(let () (begin (define-values (x y) (values 20 22))) (+ x y))':              '42'
	} {
		assert value_binding_text(source) == expected, source
	}
	mut vm := new()
	assert vm.eval('(define-values (x y) (values 20 22))') or { panic(err) }.kind() == .unspecified
	assert vm.eval('(+ x y)') or { panic(err) }.as_integer() or { panic(err) } == 42
	if _ := vm.eval('(define-values (x missing) (values 1))') {
		assert false
	}
	assert vm.lookup('x') or { panic(err) }.as_integer() or { panic(err) } == 20
	if _ := vm.lookup('missing') {
		assert false
	}
}

fn test_value_binding_errors_are_located_and_leave_the_vm_usable() {
	for source in ['(let-values)', '(let-values ())', '(let-values ((x)) x)',
		'(let-values (((x x) (values 1 2))) x)', '(let-values (((x) 1) ((x) 2)) x)',
		'(let-values (((x y) (values 1))) x)', '(let-values (((x) (values))) x)',
		'(let-values ((() 1)) 42)', '(let-values (((x) (values 1 2))) x)',
		'(let*-values (((x x) (values 1 2))) x)', '(define-values)',
		'(define-values (x x) (values 1 2))', '(define-values (1) 1)',
		'(let () (define x 1) (define-values (x y) (values 2 3)) x)', '(+ 1 (define-values (x) 1))'] {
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
}

fn test_value_binding_hygiene_shadowing_and_vile_syntax() {
	for name in ['let-values', 'let*-values', 'define-values'] {
		assert value_binding_text('(let ((${name} +)) (${name} 20 22))') == '42'
	}
	assert value_binding_text('(define-syntax bind (syntax-rules () ((_ result) (let-values (((x y) (values 20 22))) (set! result (+ x y))))))
		(let ((x 99) (let-values #f) (result 0)) (bind result) (list x result))') == '(99 42)'
	mut vm := new()
	assert vm.eval_alt('define-values((x,y),values(20,22))\nx+y') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval_alt('let-values((((a,b),values(20,22)),),a+b)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval_alt('let*-values((((a,),20),((b,),a+2)),a+b)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_value_binding_continuation_reentry_creates_fresh_captured_locations() {
	mut vm := new()
	source := '(define saved #f) (define fs (list))
		(let-values (((x) (call/cc (lambda (k) (set! saved k) 1))))
		  (set! fs (cons (lambda () x) fs)) (map (lambda (f) (f)) fs))'
	assert write(vm.eval(source) or { panic(err) }) or { panic(err) } == '(1)'
	gc_collect()
	assert write(vm.eval('(saved 2)') or { panic(err) }) or { panic(err) } == '(2 1)'
	gc_collect()
	assert write(vm.eval('(saved 3)') or { panic(err) }) or { panic(err) } == '(3 2 1)'
}

fn test_multiple_value_bindings_preserve_tail_calls_and_native_results() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 2 }) or { panic(err) }
	for name in ['let-values', 'let*-values'] {
		assert vm.eval('(let loop ((n 100000) (acc 0))
		  (if (= n 0) acc (${name} (((next sum) (values (- n 1) (+ n acc)))) (loop next sum))))') or { panic(err) }.as_integer() or { panic(err) } == 5000050000
	}
	vm.register('native-results', fn (mut _vm VM, _args []Value) !Value {
		gc_collect()
		return values([integer(20), integer(22)])
	}) or { panic(err) }
	assert vm.eval('(let-values (((x y) (native-results))) (+ x y))') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_flat_multiple_value_binding_groups_do_not_recurse_during_compilation() {
	assert value_binding_text('(let*-values (' + '((x) 42) '.repeat(3000) + ') x)') == '42'
	mut bindings := []string{len: 2000}
	for i in 0 .. bindings.len { bindings[i] = '((x${i}) ${i})' }
	assert value_binding_text('(let-values (${bindings.join(' ')}) (+ x0 x1999))') == '1999'
}
