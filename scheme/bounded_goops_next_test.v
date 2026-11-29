module scheme

import arena

fn apply_without_next_storage(mut vm VM, mut machine Machine, argc int) ! {
	mut denied := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	denied.push()
	defer {
		denied.pop()
		denied.free()
	}
	machine.apply(mut vm, argc, false)!
}

fn check_goops_next_denial(mut vm VM, extended bool) !Value {
	source := if extended {
		'(method* ((x <number>) #:optional (z 3) #:key (k 2)) (next-method))'
	} else {
		'(method ((x <number>)) (next-method))'
	}
	method := vm.eval(source)!.goops_method_pointer()
	procedure := method.procedure
	function := procedure.procedure_pointer().function
	assert function.goops_next_slot >= 0
	assert function.slot_count < 32
	next := vm.eval('(lambda args args)')!
	caller := &Function{ code: &Code{} }
	parent := &Environment{ slots: [integer(41)], escaped: true }
	mut scope := &Environment{ slots: value_storage(function.slot_count) }
	mut stack := []Value{cap: 5}
	stack << procedure
	stack << integer(7)
	if extended { stack << vm.eval('(vector 8 #:k 9)')!.vector_pointer().items }
	mut machine := Machine{
		function: caller
		env: parent
		stack: stack
		frames: []CallFrame{cap: 1}
		cached: 1
		goops_pending_next: next
	}
	machine.spares[function.slot_count] = scope
	mut rejected := ?IError(none)
	apply_without_next_storage(mut vm, mut machine, stack.len - 1) or { rejected = err }
	err := rejected or { return error('next-method construction ignored the zero chunk budget') }
	assert err is ResourceLimitRequest
	if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
	assert voidptr(machine.function) == voidptr(caller)
	assert voidptr(machine.env) == voidptr(parent)
	assert machine.frames.len == 0
	assert machine.stack.len == stack.len
	assert eqv(machine.goops_pending_next, next)
	assert scope.slots[function.goops_next_slot].tag == .uninitialized
	assert !scope.escaped
	assert vm.owner.bounded_files.interrupted == none
	return vm.call(vm.lookup('saved')!, [])
}

fn goops_next_denial_case(extended bool) ! {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define cell (let ((n 41)) (cons (lambda () (set! n (+ n 1)) n) (lambda () n))))
		(define (saved) ((cdr cell)))')!
	assert instance.run(fn [extended] (mut vm VM) !Value {
		return check_goops_next_denial(mut vm, extended)
	})!.as_integer()! == 41
	assert instance.eval('(saved)')!.as_integer()! == 41
	assert instance.eval_alt('saved()')!.as_integer()! == 41
	assert instance.eval('((car cell))')!.as_integer()! == 42
}

fn test_denied_ordinary_next_method_metadata_preserves_the_caller() {
	goops_next_denial_case(false)!
}

fn test_denied_keyword_next_method_metadata_preserves_the_caller() {
	goops_next_denial_case(true)!
}

fn check_next_publication_budget(vm &VM, function &Function, procedure Value, next Value, budget u64) !bool {
	parent := &Environment{ slots: [integer(41)] }
	mut scope := &Environment{ parent: parent, slots: value_storage(function.slot_count) }
	mut machine := Machine{ stack: [procedure, integer(7)], goops_pending_next: next }
	mut denied := arena.new(chunk_size: 32, limits: arena.ChunkLimits{ max_live_bytes: budget })
	denied.push()
	defer {
		denied.pop()
		denied.free()
	}
	machine.bind_goops_next(vm, mut scope, function, 0, 1, 1) or {
		assert err is ResourceLimitRequest
		assert !scope.escaped && !parent.escaped
		assert scope.slots[function.goops_next_slot].tag == .unspecified
		assert eqv(machine.goops_pending_next, next)
		return denied.used() > 0
	}
	assert scope.escaped && parent.escaped
	// This test's child owns the staged result; discard the sole published
	// reference before its storage is released by the defer above.
	scope.slots[function.goops_next_slot] = Value{}
	return false
}

fn test_denied_next_method_publication_keeps_its_activation_unescaped() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.run(fn (mut vm VM) !Value {
		method := vm.eval('(method ((x <number>)) (next-method))')!.goops_method_pointer()
		function := method.procedure.procedure_pointer().function
		next := vm.eval('(lambda (x) x)')!
		mut partial_denials := 0
		for budget in [u64(64), 96, 128, 160, 192, 224, 256] {
			if check_next_publication_budget(vm, function, method.procedure, next, budget)! {
				partial_denials++
			}
		}
		assert partial_denials > 0
		assert vm.owner.bounded_files.interrupted == none
		return integer(42)
	})!
	assert instance.eval('(+ 40 2)')!.as_integer()! == 42
}

fn test_bounded_next_methods_keep_current_formals_keywords_and_escaped_calls() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define m
		(method* ((x <number>) #:optional (z 3) #:key (k 2))
		  (set! x (+ x 1)) (set! z (+ z 2)) (set! k 99)
		  (lambda () (next-method))))
		(define bound ((slot-ref m (quote make-procedure)) (lambda args args)))
		(define first (bound 4))
		(define second (bound 8 10 #:k 9))')!
	gc_collect()
	assert write(instance.eval('(list (first) (second))')!)! == '((5 5) (9 12 #:k 9))'
	assert write(instance.eval_alt('list(first(), second())')!)! == '((5 5) (9 12 #:k 9))'
}
