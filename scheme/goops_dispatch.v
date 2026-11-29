module scheme

struct GoopsNoApplicable {
	Error
}

fn (e GoopsNoApplicable) msg() string { return 'no applicable method' }

struct GoopsNoNext {
	Error
}

fn (e GoopsNoNext) msg() string { return 'no next method' }

fn goops_no_applicable_default(mut vm VM, args []Value) !Value {
	check_arity('no-applicable-method', args.len, 2, 2)!
	vm.checked_goops_generic(args[0])!
	return failure('no applicable method')
}

fn goops_no_next_default(mut vm VM, args []Value) !Value {
	check_arity('no-next-method', args.len, 2, 2)!
	vm.checked_goops_generic(args[0])!
	return failure('no next method')
}

fn goops_no_method_default(mut vm VM, args []Value) !Value {
	check_arity('no-method', args.len, 2, 2)!
	vm.checked_goops_generic(args[0])!
	return failure('no method defined')
}

fn (mut vm VM) goops_dispatch_hook(name string, callback NativeFn) Value {
	generic := goops_new_generic(mut vm, text_value(.symbol, name))
	method := goops_method_value(&GoopsMethod{
		owner:            vm.owner
		allocation_owner: v_arena_current()
		type_class: vm.goops.method_class
		specializers:     [vm.goops.generic_class, vm.goops.top]
		procedure:        procedure_value(&Procedure{ owner: vm.owner, mode: .native, name: name, native: callback })
	})
	vm.goops_add_method(generic, method) or { panic(err) }
	vm.bind_global(name, generic)
	return generic
}

fn (mut vm VM) install_goops_dispatch_hooks() {
	vm.goops.no_applicable = vm.goops_dispatch_hook('no-applicable-method', goops_no_applicable_default)
	vm.goops.no_next = vm.goops_dispatch_hook('no-next-method', goops_no_next_default)
	vm.goops_dispatch_hook('no-method', goops_no_method_default)
	function := &Function{
		code:         unsafe { nil }
		params:       2
		slot_count:   2
		instructions: [bridge_instruction(.goops_retry_enter, 0, 0),
			bridge_instruction(.goops_retry_finish, 0, 0)]
	}
	vm.goops.retry = procedure_value(&Procedure{ owner: vm.owner, mode: .closure, name: 'no-applicable-method', function: function })
}

@[noinline]
fn (mut m Machine) prepare_goops_retry(vm &VM, generic Value, call_base int) {
	args := list(m.arguments(call_base + 1))
	m.truncate(call_base)
	m.push(vm.goops.retry)
	m.push(generic)
	m.push(args)
}

@[noinline]
fn (mut m Machine) prepare_goops_no_next(vm &VM, state &GoopsNextState, call_base int) {
	args := list(m.arguments(call_base + 1))
	m.truncate(call_base)
	m.push(vm.goops.no_next)
	m.push(state.generic)
	m.push(args)
}

fn (mut m Machine) enter_goops_retry(mut vm VM) ! {
	m.push(vm.goops.no_applicable)
	m.push(m.env.slots[0])
	m.push(m.env.slots[1])
	m.apply(mut vm, 2, false)!
}

fn (mut m Machine) finish_goops_retry(mut vm VM) ! {
	m.pop_value()
	generic := m.env.slots[0]
	args := m.env.slots[1]
	count := args.list_length()!
	m.push(generic)
	mut cursor := args
	for _ in 0 .. count {
		pair := cursor.pair_pointer()
		m.push(pair.car)
		cursor = pair.cdr
	}
	m.apply(mut vm, count, true)!
}
