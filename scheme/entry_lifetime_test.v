module scheme

import arena

fn test_host_entries_keep_returned_cells_closures_and_multiple_values() {
	mut vm := new()
	factory := vm.eval('(lambda (n)
		(let ((cell (cons n 0)))
		 (values cell (lambda (delta)
		  (set-car! cell (+ (car cell) delta)) cell))))') or { panic(err) }
	mut cells := []Value{}
	mut callbacks := []Value{}
	for n in 0 .. 64 {
		values := vm.call(factory, [integer(n)]) or { panic(err) }.as_values()
		cells << values[0]
		callbacks << values[1]
	}
	gc_collect()
	for n in 0 .. callbacks.len {
		value := vm.call_small(callbacks[n], integer(10), Value{}, 1) or { panic(err) }
		assert eqv(value, cells[n])
		assert cells[n].pair_pointer().car.as_integer() or { panic(err) } == n + 10
	}
	assert vm.active.len == 0
}

fn test_host_entry_cleanup_preserves_saved_continuation_frames_and_winders() {
	mut vm := new()
	vm.eval('(define saved #f) (define winds 0)
		(define (capture n)
		 (dynamic-wind (lambda () (set! winds (+ winds 1)))
		  (lambda () (+ n (call/cc (lambda (k) (set! saved k) 1))))
		  (lambda () (set! winds (+ winds 10)))))') or { panic(err) }
	callback := vm.lookup('capture') or { panic(err) }
	assert vm.call(callback, [integer(40)]) or { panic(err) }.as_integer() or { panic(err) } == 41
	continuation := vm.lookup('saved') or { panic(err) }
	gc_collect()
	for n in 2 .. 12 {
		assert vm.call_small(continuation, integer(n), Value{}, 1) or { panic(err) }.as_integer() or { panic(err) } == 40 + n
	}
	assert vm.lookup('winds') or { panic(err) }.as_integer() or { panic(err) } == 121
	assert vm.active.len == 0
}

fn entry_lifetime_reenter(mut vm VM, args []Value) !Value {
	// Keep a view of the outer stack live across growth and cleanup of the inner.
	vm.call(vm.lookup('worker')!, [integer(35)])!
	return vector(args)
}

fn test_entry_cleanup_leaves_borrowed_outer_arguments_and_source_errors_valid() {
	mut vm := new()
	vm.register('reenter', entry_lifetime_reenter) or { panic(err) }
	vm.eval('(define (worker n) (if (= n 0) 0 (+ n (worker (- n 1)))))') or { panic(err) }
	callback := vm.lookup('reenter') or { panic(err) }
	for n in 0 .. 8 {
		value := vm.call_small(callback, integer(n), integer(42), 2) or { panic(err) }
		assert value.vector_pointer().items[0].as_integer() or { panic(err) } == n
		assert value.vector_pointer().items[1].as_integer() or { panic(err) } == 42
		if _ := vm.eval('\n(car 0)') { assert false } else {
			assert err is EvalError
			assert err.line == 2
			assert err.msg().contains('pair')
		}
	}
	assert vm.active.len == 0
}

fn test_entry_storage_cleanup_respects_owned_and_borrowed_arena_lifetimes() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	callback := vm.eval('(let ((n 0)) (lambda () (set! n (+ n 1)) n))') or { panic(err) }
	owner.pop()
	for n in 1 .. 8 {
		mut borrowed := arena.new()
		borrowed.push()
		assert vm.call(callback, []) or { panic(err) }.as_integer() or { panic(err) } == n
		borrowed.pop()
		borrowed.free()
	}
	owner.push()
	assert vm.call(callback, []) or { panic(err) }.as_integer() or { panic(err) } == 8
	owner.pop()
	owner.free()
}
