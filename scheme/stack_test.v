module scheme

fn test_owned_stack_growth_preserves_values_gc_roots_and_clears_discarded_handles() {
	mut machine := Machine{ stack: []Value{cap: 4} }
	for i in 0 .. 8193 {
		machine.push(if i % 17 == 0 { cons(integer(i), nil_value()) } else { integer(i) })
	}
	gc_collect()
	for i, value in machine.stack {
		actual := if i % 17 == 0 { value.pair_pointer().car } else { value }
		assert actual.as_integer() or { panic(err) } == i
	}
	old_length := machine.stack.len
	storage := machine.stack.data
	machine.truncate(3)
	for i in 3 .. old_length {
		// This range remains allocated spare capacity, owned by this machine.
		value := unsafe { (&Value(storage))[i] }
		assert value.tag == .unspecified
		assert value.pointer() == unsafe { nil }
	}
	capacity := machine.stack.cap
	for i in 3 .. capacity { machine.push(integer(i)) }
	assert machine.stack.data == storage
	assert machine.stack.len == capacity
	machine.push(integer(capacity))
	assert machine.stack.cap > capacity
	assert machine.stack.last().as_integer() or { panic(err) } == capacity
}

fn test_large_live_operand_prefix_survives_stack_growth_capture_and_repeated_reentry() {
	mut vm := new()
	mut operands := []string{len: 1024}
	for i in 0 .. operands.len { operands[i] = i.str() }
	operands[512] = '(call/cc (lambda (k) (set! saved k) -1))'
	initial := vm.eval('(define saved #f) (list ${operands.join(' ')})') or { panic(err) }
	assert initial.list_length() or { panic(err) } == 1024
	saved := vm.lookup('saved') or { panic(err) }
	for replacement in 0 .. 20 {
		gc_collect()
		mut result := vm.call(saved, [integer(replacement)]) or { panic(err) }
		for i in 0 .. 1024 {
			pair := result.pair_pointer()
			assert pair.car.as_integer() or { panic(err) } == if i == 512 { replacement } else { i }
			result = pair.cdr
		}
		assert result.tag == .nil
	}
}

fn test_borrowed_argument_views_remain_valid_through_nested_vm_execution() {
	mut vm := new()
	vm.register('nested', fn (mut vm VM, args []Value) !Value {
		check_arity('nested', args.len, 2, 2)!
		before := args[0]
		// This recursively enters a different machine and grows its stack. The
		// outer borrowed view must keep pointing at its own unchanged operands.
		value := vm.eval('(length (list ${'1 '.repeat(2048)}))')!
		if value.as_integer()! != 2048 { return failure('unexpected nested result') }
		if !eqv(args[0], before) { return failure('borrowed operand changed') }
		return numeric_add(args[0], args[1])
	}) or { panic(err) }
	assert vm.eval('(+ 1 (nested 20 21))') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.active.len == 0
}
