module scheme

struct GoopsMissingSlot {
	Error
}

fn (e GoopsMissingSlot) msg() string { return 'missing slot' }

struct GoopsUnboundSlot {
	Error
}

fn (e GoopsUnboundSlot) msg() string { return 'unbound slot' }

// Immutable process-wide sentinels let anticipated slot misses flow through
// Result handling without allocating an error object in the active arena.
const goops_missing_slot_error = &GoopsMissingSlot{}
const goops_unbound_slot_error = &GoopsUnboundSlot{}

fn goops_missing_slot_default(mut vm VM, args []Value) !Value {
	check_arity('slot-missing', args.len, 2, 3)!
	vm.checked_goops_class(args[0])!
	name := args.last()
	if name.tag != .symbol { return failure('slot name must be a symbol') }
	return failure('missing slot ${name.text()}')
}

fn goops_unbound_slot_default(mut vm VM, args []Value) !Value {
	check_arity('slot-unbound', args.len, 1, 3)!
	if args.len == 1 {
		vm.goops_class_for(args[0])!
		return failure('unbound slot in object')
	}
	vm.checked_goops_class(args[0])!
	name := args.last()
	if name.tag != .symbol { return failure('slot name must be a symbol') }
	return failure('unbound slot ${name.text()}')
}

fn (mut vm VM) add_goops_slot_hook_method(generic Value, specializers []&GoopsClass, procedure Value) {
	method := goops_method_value(&GoopsMethod{ owner: vm.owner, allocation_owner: v_arena_current(), type_class: vm.goops.method_class, specializers: specializers, procedure: procedure })
	vm.goops_add_method(generic, method) or { panic(err) }
}

fn (mut vm VM) install_goops_slot_hooks() {
	missing := goops_new_generic(mut vm, text_value(.symbol, 'slot-missing'))
	unbound := goops_new_generic(mut vm, text_value(.symbol, 'slot-unbound'))
	vm.goops.slot_missing = missing
	vm.goops.slot_unbound = unbound
	vm.bind_global('slot-missing', missing)
	vm.bind_global('slot-unbound', unbound)
	missing_default := procedure_value(&Procedure{ owner: vm.owner, mode: .native, name: 'slot-missing', native: goops_missing_slot_default })
	unbound_default := procedure_value(&Procedure{ owner: vm.owner, mode: .native, name: 'slot-unbound', native: goops_unbound_slot_default })
	vm.add_goops_slot_hook_method(missing, [vm.goops.meta, vm.goops.top], missing_default)
	vm.add_goops_slot_hook_method(missing, [vm.goops.meta, vm.goops.object, vm.goops.top], missing_default)
	vm.add_goops_slot_hook_method(unbound, [vm.goops.object], unbound_default)
	vm.add_goops_slot_hook_method(unbound, [vm.goops.meta, vm.goops.top], unbound_default)
	vm.add_goops_slot_hook_method(unbound, [vm.goops.meta, vm.goops.object, vm.goops.top], unbound_default)
	// The default four-argument method delegates on this machine to the
	// customizable three-argument method, dropping the attempted new value.
	write_default := &Function{
		code:         unsafe { nil }
		params:       4
		slot_count:   4
		constants:    [missing]
		instructions: [bridge_instruction(.constant, 0, 0), bridge_instruction(.local, 0, 0),
			bridge_instruction(.local, 0, 1), bridge_instruction(.local, 0, 2),
			bridge_instruction(.tail_call, 3, 0)]
	}
	vm.add_goops_slot_hook_method(missing, [vm.goops.meta, vm.goops.object, vm.goops.top, vm.goops.top], procedure_value(&Procedure{ owner: vm.owner, mode: .closure, name: 'slot-missing', function: write_default }))
	read_bridge := &Function{
		code:         unsafe { nil }
		params:       3
		slot_count:   3
		instructions: [
			bridge_instruction(.goops_missing_enter, 0, 0),
			bridge_instruction(.goops_missing_read_finish, 0, 0),
		]
	}
	bound_bridge := &Function{
		code:         unsafe { nil }
		params:       3
		slot_count:   3
		instructions: [
			bridge_instruction(.goops_missing_enter, 0, 0),
			bridge_instruction(.goops_bound_finish, 0, 0),
		]
	}
	virtual_bridge := &Function{
		code:         unsafe { nil }
		params:       3
		slot_count:   3
		instructions: [
			bridge_instruction(.goops_virtual_read_enter, 0, 0),
			bridge_instruction(.goops_virtual_read_finish, 0, 0),
		]
	}
	vm.goops.virtual_read = procedure_value(&Procedure{ owner: vm.owner, mode: .closure, name: 'slot-ref', function: virtual_bridge })
	vm.goops.missing_read = procedure_value(&Procedure{ owner: vm.owner, mode: .closure, name: 'slot-ref', function: read_bridge })
	vm.goops.missing_bound = procedure_value(&Procedure{ owner: vm.owner, mode: .closure, name: 'slot-bound?', function: bound_bridge })
}

fn (mut m Machine) enter_goops_virtual_read(mut vm VM) ! {
	m.push(m.env.slots[0])
	m.push(m.env.slots[1])
	m.apply(mut vm, 1, false)!
}

fn (mut m Machine) finish_goops_virtual_read(mut vm VM) ! {
	value := m.pop_value()
	if !vm.goops_unbound(value) {
		m.finish_call(value)
		return
	}
	object := m.env.slots[1]
	m.push(vm.goops.slot_unbound)
	m.push(goops_class_value(vm.goops_class_for(object)!))
	m.push(object)
	m.push(m.env.slots[2])
	m.apply(mut vm, 3, true)!
}

fn (mut m Machine) enter_goops_missing(mut vm VM) ! {
	m.push(vm.goops.slot_missing)
	for i in 0 .. 3 { m.push(m.env.slots[i]) }
	m.apply(mut vm, 3, false)!
}

fn (mut m Machine) finish_goops_missing_read(mut vm VM) ! {
	value := m.pop_value()
	if !vm.goops_unbound(value) {
		m.finish_call(value)
		return
	}
	m.push(vm.goops.slot_unbound)
	for i in 0 .. 3 { m.push(m.env.slots[i]) }
	m.apply(mut vm, 3, true)!
}

@[noinline]
fn (mut m Machine) prepare_missing_slot(vm &VM, base int, object Value, name Value, setter bool, bound bool, value Value) !int {
	class := goops_class_value(vm.goops_class_for(object)!)
	m.truncate(base)
	m.push(if setter {
		vm.goops.slot_missing
	} else if bound {
		vm.goops.missing_bound
	} else {
		vm.goops.missing_read
	})
	m.push(class)
	m.push(object)
	m.push(name)
	if setter {
		m.push(value)
		return 4
	}
	return 3
}

@[noinline]
fn (mut m Machine) prepare_unbound_slot(vm &VM, base int, object Value, name Value, shared bool) !int {
	class := goops_class_value(vm.goops_class_for(object)!)
	m.truncate(base)
	m.push(vm.goops.slot_unbound)
	if shared { m.push(class) }
	m.push(object)
	if shared {
		m.push(name)
		return 3
	}
	return 1
}

@[direct_array_access]
fn (mut m Machine) apply_goops_slot(mut vm VM, p &Procedure, base int, argc int, tail bool) !int {
	accessor := p.mode in [.goops_slot_get, .goops_slot_set]
	setter := p.mode in [.goops_slot_set, .goops_slot_set_direct, .goops_class_slot_set]
	bound := p.mode == .goops_slot_bound
	class_slot := p.mode in [.goops_class_slot_ref, .goops_class_slot_set]
	required := if accessor {
		if setter { 2 } else { 1 }
	} else {
		if setter { 3 } else { 2 }
	}
	check_arity(p.name, argc, required, required)!
	object := m.stack[base + 1]
	name := if accessor { p.env.slots[0] } else { m.stack[base + 2] }
	if !accessor && !class_slot && name.tag != .symbol {
		return failure('${p.name} needs a symbol slot name')
	}
	value := if setter { m.stack[base + required] } else { Value{} }
	if setter { goops_check_slot_value(value)! }
	if class_slot {
		slot := vm.goops_class_slot_definition(object, name, p.name) or {
			if err is GoopsMissingSlot {
				m.truncate(base)
				m.push(vm.goops.slot_missing)
				m.push(object)
				m.push(name)
				return 2
			}
			return err
		}
		if setter { unsafe { *slot.shared = value } }
		result := if setter { unspecified() } else { unsafe { *slot.shared } }
		if vm.goops_unbound(result) {
			m.truncate(base)
			m.push(vm.goops.slot_unbound)
			m.push(object)
			m.push(name)
			return 2
		}
		if tail {
			m.finish_call(result)
		} else {
			m.truncate(base + 1)
			container_store_validated(mut m.stack, base, result)
		}
		return 0
	}
	slot := vm.goops_slot_definition(object, name.text()) or {
		if err is GoopsMissingSlot {
			return m.prepare_missing_slot(vm, base, object, name, setter, bound, value)
		}
		return err
	}
	if slot.virtual {
		if bound {
			container_store_validated(mut m.stack, base, vm.goops_slot_bound_bridge)
			container_store_validated(mut m.stack, base + 1, slot.virtual_getter)
			container_store_validated(mut m.stack, base + 2, object)
			return 2
		}
		if setter {
			container_store_validated(mut m.stack, base, slot.virtual_setter)
			if !accessor {
				container_store_validated(mut m.stack, base + 2, value)
				m.truncate(base + 3)
			}
			return 2
		}
		// Reuse the operand packet and retain only what the unbound continuation
		// needs. The class is available from the validated instance if required.
		container_store_validated(mut m.stack, base, vm.goops.virtual_read)
		container_store_validated(mut m.stack, base + 1, slot.virtual_getter)
		if accessor {
			m.push(object)
		} else {
			container_store_validated(mut m.stack, base + 2, object)
		}
		m.push(name)
		return 3
	}

	result := if bound {
		boolean(!vm.goops_unbound(vm.goops_slot_raw_read(object, slot)!))
	} else if setter {
		vm.goops_slot_write_validated(object, slot, value)!
	} else {
		vm.goops_slot_read_resolved(object, slot) or {
			if err is GoopsUnboundSlot {
				return m.prepare_unbound_slot(vm, base, object, name, slot.class_allocated)
			}
			return err
		}
	}
	if tail {
		m.finish_call(result)
	} else {
		m.truncate(base + 1)
		container_store_validated(mut m.stack, base, result)
	}
	return 0
}
