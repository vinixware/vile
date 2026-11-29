module scheme

fn test_capture_analysis_drops_unused_outer_scopes_and_caches_closed_code() {
	mut vm := new()
	procedure := vm.eval('(let ((unused (make-vector 100000))) (lambda () 42))') or { panic(err) }
	p := procedure.procedure_pointer()
	assert isnil(p.env)
	assert p.function.capture_depth == 0
	vm.eval('(define (make-closed) (lambda (x) (+ x 1)))') or { panic(err) }
	first := vm.eval('(make-closed)') or { panic(err) }
	second := vm.eval('(make-closed)') or { panic(err) }
	// R5RS permits sharing procedures with indistinguishable behavior. A cached
	// no-capture procedure must not retain the activation that produced it.
	assert first.pointer() == second.pointer()
	assert isnil(first.procedure_pointer().env)
	gc_collect()
	assert vm.call(procedure, []) or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_capture_analysis_preserves_deep_descendants_mutation_and_let_star_initializers() {
	for source, expected in {
		'((((lambda (x) (lambda () (lambda () x))) 42)))':                             '42'
		'((let ((x 41)) (lambda () (let ((f (lambda () (set! x (+ x 1)) x))) (f)))))': '42'
		'(let* ((x 41) (middle (lambda () (lambda () x)))) ((middle)))':               '41'
		'(let* ((x 41) (a 0) (b 0) (c 0)) x)':                                         '41'
		'(let* ((x 1) (f (lambda () x)) (x 2)) (list x (f)))':                         '(2 1)'
		'(let ((x 41)) (let loop ((n 1)) (if (= n 0) (+ x 1) (loop (- n 1)))))':       '42'
	} {
		mut vm := new()
		value := vm.eval(source) or { panic('${source}: ${err}') }
		assert write(value) or { panic(err) } == expected, source
	}
	mut vm := new()
	source := '(let* ((captured 42) ' + '(unused 0) '.repeat(3000) + ') (lambda () captured))'
	procedure := vm.eval(source) or { panic(err) }
	assert vm.call(procedure, []) or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_empty_closed_activations_need_no_environment_but_captured_locations_do() {
	mut vm := new()
	closed := vm.eval('(lambda () 42)') or { panic(err) }
	mut machine := Machine{}
	assert isnil(machine.activation(closed.procedure_pointer(), false))
	captured := vm.eval('(let ((x 42)) (lambda () x))') or { panic(err) }
	assert captured.procedure_pointer().function.capture_depth == 1
	assert !isnil(machine.activation(captured.procedure_pointer(), false))
}
