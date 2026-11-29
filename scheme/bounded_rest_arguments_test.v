module scheme

import arena

fn apply_without_rest_storage(mut vm VM, mut machine Machine, argc int) ! {
	mut denied := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	denied.push()
	defer {
		denied.pop()
		denied.free()
	}
	machine.apply(mut vm, argc, false)!
}

fn check_denied_rest_arguments(mut vm VM, source string, arguments []Value, empty bool) ! {
	procedure := vm.eval(source)!
	p := procedure.procedure_pointer()
	function := p.function
	caller := &Function{ code: &Code{} }
	parent := &Environment{ slots: [integer(41)], escaped: true }
	mut scope := &Environment{ slots: value_storage(function.slot_count) }
	mut stack := []Value{cap: arguments.len + 1}
	stack << procedure
	stack << arguments
	mut machine := Machine{
		function: caller
		env: parent
		stack: stack
		frames: []CallFrame{cap: 1}
		cached: 1
	}
	machine.spares[function.slot_count] = scope
	mut rejected := ?IError(none)
	apply_without_rest_storage(mut vm, mut machine, arguments.len) or { rejected = err }
	if empty {
		assert rejected == none
		slot := if p.mode == .closure_star { function.star.rest_slot } else { function.params }
		assert scope.slots[slot].tag == .nil
		assert voidptr(machine.function) == voidptr(function)
	} else {
		err := rejected or { return error('rest construction ignored the zero chunk budget') }
		assert err is ResourceLimitRequest
		if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
		assert voidptr(machine.function) == voidptr(caller)
		assert voidptr(machine.env) == voidptr(parent)
		assert machine.frames.len == 0
		assert machine.stack.len == arguments.len + 1
	}
	assert parent.slots[0].as_integer()! == 41
	assert vm.owner.bounded_files.interrupted == none
}

fn test_denied_ordinary_rest_arguments_preserve_the_native_caller() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define cell (let ((n 41)) (cons (lambda () (set! n (+ n 1)) n) (lambda () n))))
		(define (saved) ((cdr cell)))')!
	instance.run(fn (mut vm VM) !Value {
		check_denied_rest_arguments(mut vm, '(lambda (head . rest) rest)', [integer(7), integer(8), integer(9)], false)!
		return vm.call(vm.lookup('saved')!, [])
	})!
	assert instance.eval('(saved)')!.as_integer()! == 41
	assert instance.eval_alt('saved()')!.as_integer()! == 41
	assert instance.eval('((car cell))')!.as_integer()! == 42
}

fn test_denied_extended_rest_arguments_preserve_keyword_binding_and_the_native_caller() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)')!
	instance.run(fn (mut vm VM) !Value {
		packet := vm.eval('(vector 7 8 #:k 9)')!
		check_denied_rest_arguments(mut vm, '(lambda* (head #:optional extra #:key k #:rest rest) rest)', packet.vector_pointer().items, false)!
		return vm.call(vm.lookup('saved')!, [])
	})!
	assert instance.eval('(saved)')!.as_integer()! == 42
	assert instance.eval_alt('saved()')!.as_integer()! == 42
}

fn test_empty_rest_arguments_need_no_allocation_in_either_call_path() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.run(fn (mut vm VM) !Value {
		check_denied_rest_arguments(mut vm, '(lambda (head . rest) rest)', [integer(7)], true)!
		check_denied_rest_arguments(mut vm, '(lambda* (head #:optional extra #:key k #:rest rest) rest)', [integer(7)], true)!
		return integer(42)
	})!
}

fn test_bounded_rest_spines_are_fresh_and_keep_shared_argument_identity() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	actual := instance.eval('(define shared (vector 1))
		(define (collect . rest) rest)
		(define first (collect shared 2 3))
		(define second (collect shared 2 3))
		(set-car! (cdr first) 9)
		(vector-set! (car first) 0 42)
		(list (eq? first second) (eq? (car first) shared)
		      (eq? (car second) shared) (cdr first) (cdr second) shared)')!
	assert write(actual)! == '(#f #t #t (9 3) (2 3) #(42))'
	gc_collect()
	assert write(instance.eval('(cdr first)')!)! == '(9 3)'
}

fn test_bounded_extended_rest_retains_keyword_packets_and_continuation_aliases() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define again #f)
		(define collected ((lambda* (a #:optional (b 2) #:key (k 3) #:rest rest)
		  (call/cc (lambda (resume) (set! again resume) #f))
		  (cons (list a b k) rest)) 1 4 #:k 5 #:k 6))')!
	instance.eval('(set-car! (cdr (cdr collected)) 42)')!
	instance.eval('(again #t)')!
	assert write(instance.eval('collected')!)! == '((1 4 6) #:k 42 #:k 6)'
	gc_collect()
	assert write(instance.eval_alt('collected')!)! == '((1 4 6) #:k 42 #:k 6)'
}

fn test_bounded_vile_rest_formals_share_keyword_rules_with_scheme_calls() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	actual := instance.eval_alt('collect := fn(head, #:optional, (extra, 2), #:key, (k, 3), #:rest, rest) {
		list(head, extra, k, rest)
	}
	collect(1, #:k, 5, #:k, 6)')!
	assert write(actual)! == '(1 2 6 (#:k 5 #:k 6))'
	if _ := instance.eval_alt('collect(1, #:unknown, 9)') {
		panic('rest accepted an unknown keyword')
	}
	assert write(instance.eval('(collect 1 4 #:k 7)')!)! == '(1 4 7 (#:k 7))'
}
