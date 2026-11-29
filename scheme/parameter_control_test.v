module scheme

fn parameter_control_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_parameter_continuations_restore_shared_locations_without_reconverting() {
	mut vm := new()
	vm.eval('(define calls 0) (define saved #f)
		(define p (make-parameter 1 (lambda (x) (set! calls (+ calls 1)) (+ x 10))))') or { panic(err) }
	assert vm.eval('(parameterize ((p 2)) (call/cc (lambda (k) (set! saved k) 0))
		(p (+ (p) 1)) (p))') or { panic(err) }.as_integer() or { panic(err) } == 23
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 11
	vm.eval('(p 100)') or { panic(err) }
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 110
	for expected in [34, 45] {
		gc_collect()
		assert vm.eval('(saved 0)') or { panic(err) }.as_integer() or { panic(err) } == expected
		assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 110
		assert vm.active.len == 0
	}
	// Initial creation, binding, three setters in the body, and one root setter.
	assert vm.eval('calls') or { panic(err) }.as_integer() or { panic(err) } == 6
}

fn test_parameter_continuation_escape_exits_nested_bindings_before_return() {
	assert parameter_control_text('(define p (make-parameter 1)) (define saved #f)
		(define result (call/cc (lambda (exit)
		  (parameterize ((p 2)) (parameterize ((p 3))
		    (call/cc (lambda (k) (set! saved k) (exit (p)))))))))
		(list result (p))') == '(3 1)'
	mut vm := new()
	vm.eval('(define p (make-parameter 1)) (define saved #f)') or { panic(err) }
	assert vm.eval('(call/cc (lambda (exit) (parameterize ((p 2))
		(parameterize ((p 3)) (call/cc (lambda (k) (set! saved k) (exit 7))) (p)))))') or { panic(err) }.as_integer() or { panic(err) } == 7
	assert vm.eval('(saved 0)') or { panic(err) }.as_integer() or { panic(err) } == 3
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
}

fn test_parameter_frames_and_wind_callbacks_observe_correct_entry_and_exit_values() {
	mut vm := new()
	vm.eval('(define p (make-parameter 1)) (define saved #f) (define log (list))
		(define (note) (set! log (cons (p) log)))') or { panic(err) }
	assert vm.eval('(parameterize ((p 2))
		(dynamic-wind note
		  (lambda () (parameterize ((p 3))
		    (call/cc (lambda (k) (set! saved k) 0)) (note) (p))) note))') or { panic(err) }.as_integer() or { panic(err) } == 3
	assert write(vm.eval('(reverse log)') or { panic(err) }) or { panic(err) } == '(2 3 2)'
	gc_collect()
	assert vm.eval('(saved 0)') or { panic(err) }.as_integer() or { panic(err) } == 3
	assert write(vm.eval('(reverse log)') or { panic(err) }) or { panic(err) } == '(2 3 2 2 3 2)'
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
}

fn test_converter_continuations_preserve_private_pending_binding_values() {
	mut vm := new()
	vm.eval('(define saved #f) (define calls 0)
		(define p (make-parameter 1))
		(define q (make-parameter 2 (lambda (x)
		  (set! calls (+ calls 1))
		  (if (= x 20) (call/cc (lambda (k) (set! saved k) x)) x))))') or { panic(err) }
	assert write(vm.eval('(parameterize ((p 10) (q 20)) (list (p) (q)))') or { panic(err) }) or { panic(err) } == '(10 20)'
	for expected in [42, 43] {
		gc_collect()
		assert write(vm.eval('(saved ${expected})') or { panic(err) }) or { panic(err) } == '(10 ${expected})'
		assert write(vm.eval('(list (p) (q) calls)') or { panic(err) }) or { panic(err) } == '(1 2 2)'
	}
}

fn test_constructor_and_setter_converter_continuations_return_to_the_original_operation() {
	mut vm := new()
	vm.eval('(define created #f) (define assigned #f)
		(define p (make-parameter 1 (lambda (x)
		  (call/cc (lambda (k) (if (= x 1) (set! created k) (set! assigned k)) x)))))') or { panic(err) }
	first := vm.lookup('p') or { panic(err) }
	vm.eval('(created 42)') or { panic(err) }
	second := vm.lookup('p') or { panic(err) }
	assert !eqv(first, second)
	assert vm.call(first, []) or { panic(err) }.as_integer() or { panic(err) } == 1
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 42
	vm.eval('(p 10)') or { panic(err) }
	vm.eval('(assigned 99)') or { panic(err) }
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 99
	vm.eval('(assigned 100)') or { panic(err) }
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 100
}

fn test_early_converter_reentry_does_not_reuse_later_converted_binding_values() {
	mut vm := new()
	vm.eval('(define saved #f)
		(define p (make-parameter 1 (lambda (x)
		  (if (= x 10) (call/cc (lambda (k) (set! saved k) x)) x))))
		(define q (make-parameter 2 (lambda (x) (+ x 100))))') or { panic(err) }
	assert write(vm.eval('(parameterize ((p 10) (q 20)) (list (p) (q)))') or { panic(err) }) or { panic(err) } == '(10 120)'
	for n in [42, 43] {
		gc_collect()
		assert write(vm.eval('(saved ${n})') or { panic(err) }) or { panic(err) } == '(${n} 120)'
		assert write(vm.eval('(list (p) (q))') or { panic(err) }) or { panic(err) } == '(1 102)'
	}
}

fn test_parameter_continuations_keep_mutable_values_alive_and_share_their_locations() {
	mut vm := new()
	vm.eval('(define saved #f) (define p (make-parameter (cons 1 2)))') or { panic(err) }
	assert write(vm.eval('(parameterize ((p (cons 20 22)))
		(call/cc (lambda (k) (set! saved k) 0))
		(set-car! (p) (+ (car (p)) 1)) (p))') or { panic(err) }) or { panic(err) } == '(21 . 22)'
	for n in [22, 23] {
		gc_collect()
		assert write(vm.eval('(saved 0)') or { panic(err) }) or { panic(err) } == '(${n} . 22)'
		assert write(vm.eval('(p)') or { panic(err) }) or { panic(err) } == '(1 . 2)'
	}
}

fn test_parameter_setter_reentry_updates_its_captured_temporary_location() {
	mut vm := new()
	vm.eval('(define saved #f)
		(define p (make-parameter 1 (lambda (x)
		  (if (= x 3) (call/cc (lambda (k) (set! saved k) x)) x))))') or { panic(err) }
	assert vm.eval('(parameterize ((p 2)) (p 3) (p))') or { panic(err) }.as_integer() or { panic(err) } == 3
	for n in [42, 43] {
		gc_collect()
		assert vm.eval('(saved ${n})') or { panic(err) }.as_integer() or { panic(err) } == n
		assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
	}
}

fn test_deep_parameter_transitions_use_vm_steps_and_respect_execution_budgets() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4096 }) or { panic(err) }
	assert vm.eval('(define p (make-parameter 0)) (define saved #f)
		(define (nest n) (if (= n 0)
		  (call/cc (lambda (k) (set! saved k) (p)))
		  (parameterize ((p n)) (nest (- n 1)))))
		(nest 1000)') or { panic(err) }.as_integer() or { panic(err) } == 1
	gc_collect()
	assert vm.eval('(saved 42)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 0
	mut limited := new_with_options(Options{ max_steps: 1000, max_frames: 8 }) or { panic(err) }
	limited.eval('(define p (make-parameter 1))
		(define (again) (again))') or { panic(err) }
	if _ := limited.eval('(parameterize ((p 42)) (again))') {
		assert false
	} else {
		assert err.msg().contains('step limit')
	}
	assert limited.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
}
