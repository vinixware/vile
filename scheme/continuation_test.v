module scheme

fn cc_text(source string) string {
	mut vm := new()
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_call_cc_returns_normally_and_escapes_pending_computation() {
	for source, expected in {
		'(call/cc (lambda (k) 42))':                                                                                '42'
		'(+ 1 (call/cc (lambda (k) (k 41) 999)))':                                                                  '42'
		'(call-with-current-continuation (lambda (return) (+ 1 (return 42))))':                                     '42'
		'(eq? call/cc call-with-current-continuation)':                                                             '#t'
		'(list 1 (call/cc (lambda (k) (k 2))) 3)':                                                                  '(1 2 3)'
		'(call/cc (lambda (exit) (let loop ((xs (list 1 2 3 4))) (if (= (car xs) 3) (exit 42) (loop (cdr xs))))))': '42'
		'(call-with-values (lambda () (call/cc (lambda (k) (k 20 22)))) +)':                                        '42'
		'(call-with-values (lambda () (call/cc (lambda (k) (k)))) (lambda () 42))':                                 '42'
	} {
		assert cc_text(source) == expected, source
	}
}

fn test_continuations_are_multishot_across_eval_calls_and_preserve_live_operands() {
	mut vm := new()
	first := vm.eval('(define saved #f) (+ 10 (call/cc (lambda (k) (set! saved k) 1)))') or { panic(err) }
	assert first.as_integer() or { panic(err) } == 11
	gc_collect()
	for n in 1 .. 50 {
		result := vm.eval('(saved ${n})') or { panic(err) }
		assert result.as_integer() or { panic(err) } == n + 10
		assert vm.active.len == 0
	}
	// The earlier + operand was already evaluated at capture time.
	vm.eval('(set! + *)') or { panic(err) }
	assert vm.eval('(saved 32)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_continuations_share_binding_locations_but_preserve_all_caller_activations() {
	mut vm := new()
	first := vm.eval('(define saved #f)
		(let ((x 0)) (call/cc (lambda (k) (set! saved k) 0)) (set! x (+ x 1)) x)') or { panic(err) }
	assert first.as_integer() or { panic(err) } == 1
	assert vm.eval('(saved 0)') or { panic(err) }.as_integer() or { panic(err) } == 2
	assert vm.eval('(saved 0)') or { panic(err) }.as_integer() or { panic(err) } == 3
	vm.eval('(define kept #f)
		(define (capture) (call/cc (lambda (k) (if kept #f (set! kept k)) 0)))
		(define (outer x) (capture) (+ x 1))') or { panic(err) }
	assert vm.eval('(outer 41)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(outer 999)') or { panic(err) }.as_integer() or { panic(err) } == 1000
	gc_collect()
	assert vm.eval('(kept 0)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_continuations_restore_non_tail_frames_and_multiple_value_receivers() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 2000 }) or { panic(err) }
	value := vm.eval('(define saved #f)
		(define (recurse n) (if (= n 0) (call/cc (lambda (k) (set! saved k) 0)) (+ 1 (recurse (- n 1)))))
		(recurse 1000)') or { panic(err) }
	assert value.as_integer() or { panic(err) } == 1000
	for n in 1 .. 5 {
		gc_collect()
		assert vm.eval('(saved ${n})') or { panic(err) }.as_integer() or { panic(err) } == 1000 + n
	}
	vm.eval('(define multi #f) (call-with-values (lambda () (call/cc (lambda (k) (set! multi k) (values 1 2)))) +)') or { panic(err) }
	assert vm.eval('(multi 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(multi 1 2 3)') or { panic(err) }.as_integer() or { panic(err) } == 6
}

fn cc_native_escape(mut vm VM, _args []Value) !Value {
	vm.eval('(saved 42)')!
	return failure('native code after a nonlocal escape must not run')
}

fn cc_native_receiver(mut vm VM, args []Value) !Value {
	vm.define('saved', args[0])!
	return vm.eval('(saved 42)')
}

fn test_continuations_escape_through_native_reentry_and_initial_host_application() {
	mut vm := new()
	vm.register('escape', cc_native_escape) or { panic(err) }
	value := vm.eval('(define saved #f) (call/cc (lambda (k) (set! saved k) (escape) 999))') or { panic(err) }
	assert value.as_integer() or { panic(err) } == 42
	assert vm.active.len == 0
	vm.register('receiver', cc_native_receiver) or { panic(err) }
	call_cc := vm.lookup('call/cc') or { panic(err) }
	receiver := vm.lookup('receiver') or { panic(err) }
	assert vm.call(call_cc, [receiver]) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.active.len == 0
	continuation := vm.lookup('saved') or { panic(err) }
	assert vm.call(continuation, [integer(1), integer(2)]) or { panic(err) }.as_values().len == 2
	assert vm.call(continuation, []) or { panic(err) }.as_values().len == 0
}

fn test_resumed_contexts_remain_escape_targets_during_later_native_reentry() {
	mut vm := new()
	mut after := [0]
	vm.register('bounce', fn [mut after] (mut vm VM, _args []Value) !Value {
		vm.eval('(set! flag #f) (saved 200)')!
		after[0]++
		return integer(-1)
	}) or { panic(err) }
	assert vm.eval('(define saved #f) (define flag #f)
		(define result (let ((x (call/cc (lambda (k) (set! saved k) 1)))) (if flag (bounce) x))) result') or { panic(err) }.as_integer() or { panic(err) } == 1
	assert vm.eval('(set! flag #t) (saved 100)') or { panic(err) }.as_integer() or { panic(err) } == 200
	assert after[0] == 0
	assert vm.active.len == 0
}

fn test_continuation_owner_budget_and_error_invariants() {
	mut vm := new_with_options(Options{ max_steps: 1000, max_frames: 16 }) or { panic(err) }
	if _ := vm.eval('(define again #f) (call/cc (lambda (k) (set! again k) 0)) (again 0)') {
		assert false
	} else {
		assert err is EvalError
	}
	assert vm.active.len == 0
	assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	vm.eval('(define saved #f) (call/cc (lambda (k) (set! saved k) 1))') or { panic(err) }
	continuation := vm.lookup('saved') or { panic(err) }
	mut other := new()
	if _ := other.call(continuation, [integer(42)]) {
		assert false
	} else {
		assert err is EvalError
	}
	assert other.active.len == 0
	transfer := ContinuationTransfer{ continuation: continuation.procedure_pointer().continuation, result: integer(42) }
	assert is_control_transfer(transfer)
	other.register('foreign-transfer', fn [transfer] (mut _vm VM, _args []Value) !Value {
		return transfer
	}) or { panic(err) }
	if _ := other.eval('(foreign-transfer)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 1 && err.column == 1
		}
	}
	assert other.active.len == 0
}

fn test_continuation_argument_errors_and_restored_bridge_error_locations() {
	mut vm := new()
	for source in ['(call/cc)', '(call/cc 1)', '(call/cc 1 2)', '(call/cc (lambda () 42))',
		'(call/cc (lambda (a b) 42))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
		assert vm.active.len == 0
	}
	vm.eval('(define saved #f)\n(call-with-values (lambda () (call/cc (lambda (k) (set! saved k) (values 1 2)))) (lambda (a b) (+ a b)))') or { panic(err) }
	if _ := vm.eval('(saved 1)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 1
		}
	}
	assert vm.active.len == 0
	assert vm.eval('(saved 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
}
