module scheme

fn body_extension_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_body_declarations_can_follow_expressions_and_initializers_keep_source_order() {
	assert body_extension_text('(let () 1 (define x 42) x)') == '42'
	assert body_extension_text('(let ((trace 0))
		(let () (set! trace 1)
		  (define x (begin (set! trace (+ (* trace 10) 2)) 20))
		  (set! trace (+ (* trace 10) 3))
		  (define y (begin (set! trace (+ (* trace 10) 4)) (+ x 22)))
		  (list y trace)))') == '(42 1234)'
}

fn test_declaration_only_bodies_return_unspecified_without_exporting_locals() {
	mut vm := new()
	assert vm.eval('(let () (begin))') or { panic(err) }.kind() == .unspecified
	for source in ['(let () (define x 42))', '((lambda () (define x 42)))',
		'(let () (begin (define x 42)))', '(let () (define-values (x y) (values 20 22)))'] {
		assert vm.eval(source) or { panic('${source}: ${err}') }.kind() == .unspecified
	}
	if _ := vm.lookup('x') {
		assert false
	}
	assert vm.eval_alt('f():={x:=42}\nf()') or { panic(err) }.kind() == .unspecified
}

fn test_interleaved_definitions_keep_body_wide_scope_forward_closures_and_mutation() {
	assert body_extension_text('(let () 0
		(define get (lambda () x)) 1 (define x 42) (get))') == '42'
	assert body_extension_text('(define (make n) 0
		(define get (lambda () (set! x (+ x 1)) x))
		(define x n) get)
		(define a (make 40)) (define b (make 10)) (list (a) (a) (b))') == '(41 42 11)'
	assert body_extension_text('(let () 0 (define-values (x y) (values 20 22)) (+ x y))') == '42'
	mut vm := new()
	for source in ['(let ((x 99)) (let () x (define x 42) x))', '(let () (define x 1) 0 (define x 2) x)',
		'(list (begin 1 (define x 42) x))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
}

fn test_late_macro_generated_definitions_and_begin_groups_are_spliced_in_order() {
	assert body_extension_text('(define-syntax def (syntax-rules () ((_ name value) (define name value))))
		(let () 0 (def x 42) x)') == '42'
	assert body_extension_text('(define-syntax defs (syntax-rules () ((_ x y)
		(begin (define x 20) 1 (define y 22)))))
		(let () 0 (defs a b) (+ a b))') == '42'
	assert body_extension_text('(let ((n 0)) (let ()
		(set! n 1) (begin (set! n (+ n 1)) (define x n)) (list x n)))') == '(2 2)'
}

fn test_vile_bodies_allow_late_and_declaration_only_definitions() {
	mut vm := new()
	assert vm.eval_alt('f():={0\nx:=20\n1\ny:=22\nx+y}\nf()') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval_alt('if #t {x:=42}') or { panic(err) }.kind() == .unspecified
	assert vm.eval_alt('f():={0\nget:=fn(){x}\nx:=42\nvalues(get)}\ng:=f()\ng()') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval_alt('f():={0\ndefine-values((a,b),values(20,22))\na+b}\nf()') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_late_declarations_preserve_tail_calls_multiple_values_and_gc_lifetimes() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 2 }) or { panic(err) }
	assert vm.eval('(define (loop n acc) 0 (define next (- n 1))
		(if (= n 0) acc (loop next (+ acc n)))) (loop 100000 0)') or { panic(err) }.as_integer() or { panic(err) } == 5000050000
	assert vm.eval('(call-with-values (lambda () 0 (define x 20) (define y 22) (values x y)) +)') or { panic(err) }.as_integer() or { panic(err) } == 42
	closure := vm.eval('(let () 0 (define get (lambda () x)) (define x 42) get)') or { panic(err) }
	gc_collect()
	assert vm.call(closure, []) or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_late_declarations_keep_distinct_loop_locations_when_captured() {
	assert body_extension_text('(let ((fs (list)))
		(do ((i 0 (+ i 1))) ((= i 3))
		  (let () 0 (define get (lambda () x)) (set! fs (cons get fs)) (define x i)))
		(map (lambda (f) (f)) fs))') == '(2 1 0)'
	mut vm := new()
	assert write(vm.eval_alt('fs:=list()\ni:=0\nwhile i < 3 {0\nget:=fn(){x}\nfs=cons(get,fs)\nx:=i\ni=i+1}\nmap(fn(f){f()},fs)') or { panic(err) }) or { panic(err) } == '(2 1 0)'
}

fn test_continuations_reenter_the_same_body_locations_before_late_initializers() {
	mut vm := new()
	source := '(define ticks 0) (define fs (list)) (define saved #f)
		(let () (call/cc (lambda (k) (set! saved k) 0))
		  (define x (begin (set! ticks (+ ticks 1)) ticks))
		  (set! fs (cons (lambda () x) fs)) (map (lambda (f) (f)) fs))'
	assert write(vm.eval(source) or { panic(err) }) or { panic(err) } == '(1)'
	for n in [2, 3] {
		gc_collect()
		items := vm.eval('(saved 0)') or { panic(err) }.list_items() or { panic(err) }
		assert items.len == n
		for item in items {
			assert item.as_integer() or { panic(err) } == n
		}
	}
}
