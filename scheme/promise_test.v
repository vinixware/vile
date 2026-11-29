module scheme

fn promise_text(source string) string {
	mut vm := new()
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_delay_is_lazy_captures_bindings_and_memoizes_all_value_kinds() {
	for source, expected in {
		'(let ((x 1)) (let ((p (delay x))) (set! x 42) (force p)))':                                                           '42'
		'(define count 0) (define p (delay (begin (set! count (+ count 1)) #f))) (list count (force p) (force p) count)':      '(0 #f #f 1)'
		'(let ((p (delay (cons 1 2)))) (let ((first (force p))) (set-car! first 42) (list (eq? first (force p)) (force p))))': '(#t (42 . 2))'
		'(force (delay (force (delay 42))))':                                                                                  '42'
		'(call-with-values (lambda () (force (delay (values 20 22)))) +)':                                                     '42'
	} {
		assert promise_text(source) == expected, source
	}
	mut vm := new()
	value := vm.eval('(delay (/ 1 0))') or { panic(err) }
	assert value.kind() == .promise
	assert !promise_pointer(value).ready
}

fn test_recursive_force_keeps_the_first_completed_answer() {
	assert promise_text('(define count 0)
		(define p (delay (begin (set! count (+ count 1)) (if (> count 5) count (force p)))))
		(list (force p) (force p) count)') == '(6 6 6)'
	assert promise_text('(define started #f)
		(define p (delay (if started 1 (begin (set! started #t) (+ 100 (force p))))))
		(list (force p) (force p))') == '(1 1)'
}

fn test_forced_promises_release_thunk_environments_and_preserve_saved_continuations() {
	mut vm := new()
	value := vm.eval('(define saved #f)
		(define p (delay (let ((x (call/cc (lambda (k) (set! saved k) 1)))) (+ x 1))))
		(force p)') or { panic(err) }
	assert value.as_integer() or { panic(err) } == 2
	p := vm.lookup('p') or { panic(err) }
	data := promise_pointer(p)
	assert data.ready
	assert isnil(data.function)
	assert isnil(data.env)
	gc_collect()
	// Reenter the old thunk with a different candidate answer. Memoization must
	// retain the first completed answer instead of replacing it with 101.
	assert vm.eval('(saved 100)') or { panic(err) }.as_integer() or { panic(err) } == 2
	assert vm.eval('(force p)') or { panic(err) }.as_integer() or { panic(err) } == 2
	assert vm.active.len == 0
}

fn test_promises_avoid_unused_capture_and_foreign_execution_and_recover_after_errors() {
	mut vm := new()
	closed := vm.eval('(let ((unused (make-vector 100000))) (delay 42))') or { panic(err) }
	assert isnil(promise_pointer(closed).env)
	assert isnil(promise_pointer(closed).function.closed)
	force := vm.lookup('force') or { panic(err) }
	assert vm.call(force, [closed]) or { panic(err) }.as_integer() or { panic(err) } == 42
	mut other := new()
	foreign_force := other.lookup('force') or { panic(err) }
	if _ := other.call(foreign_force, [closed]) {
		assert false
	} else {
		assert err is EvalError
	}
	for source in ['(delay)', '(delay 1 2)', '(force)', '(force 1)', '(force 1 2)',
		'(force (delay (/ 1 0)))', '(force (delay (define x 42)))',
		'(force (delay (begin (define x 42) x)))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	assert promise_text('(define count 0) (define p (delay (begin (set! count (+ count 1)) (/ 1 0)))) count') == '0'
}
