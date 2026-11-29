module scheme

fn (mut vm VM) goops_make_low_accessors(value Value) !Value {
	return vm.install_goops_low_accessors(value, true)
}

fn (mut vm VM) install_goops_low_accessors(value Value, return_pair bool) !Value {
	mut definition := vm.checked_goops_slot_mutation(value)!
	env := &Environment{ slots: [value], escaped: true }
	raw := procedure_value(&Procedure{ owner: vm.owner, mode: .goops_low_get, name: 'slot-ref/raw', env: env })
	checked := procedure_value(&Procedure{ owner: vm.owner, mode: .goops_low_checked_get, name: 'slot-ref', env: env })
	setter := procedure_value(&Procedure{ owner: vm.owner, mode: .goops_low_set, name: 'slot-set!', env: env })
	result := if return_pair { list([raw, setter]) } else { unspecified() }
	definition.slot.raw_getter = raw
	definition.slot.checked_getter = checked
	definition.slot.raw_setter = setter
	definition.accessor_generation++
	return result
}

fn (mut vm VM) goops_slot_raw_read(object Value, slot &GoopsSlot) !Value {
	if slot.virtual { return vm.call_small(slot.virtual_getter, object, Value{}, 1) }
	if slot.class_allocated {
		if isnil(slot.shared) { return failure('shared slot has no storage') }
		return unsafe { *slot.shared }
	}
	if slot.native_field != .none { return vm.goops_native_slot_read(object, slot.native_field) }
	return unsafe { *vm.goops_field_pointer(object, slot.instance_index)! }
}

fn (mut m Machine) apply_goops_low(mut vm VM, p &Procedure, base int, argc int, tail bool) !int {
	setter := p.mode == .goops_low_set
	check_arity(p.name, argc, if setter { 2 } else { 1 }, if setter { 2 } else { 1 })!
	if setter { goops_check_slot_value(m.stack[base + 2])! }
	definition := vm.checked_goops_slot_definition(p.env.slots[0])!
	mut slot := definition.slot
	object := m.stack[base + 1]
	if !isnil(definition.class.live_class) && object.goops_kind() == .goops_instance
		&& voidptr(object.goops_instance_pointer().class) != voidptr(definition.class) {
		// A retained raw accessor still names its slot after layout replacement.
		// Resolve only this historical case; ordinary access keeps its index.
		slot = vm.goops_slot_definition(object, slot.name)!
	}
	if slot.virtual {
		if setter {
			container_store_validated(mut m.stack, base, slot.virtual_setter)
			return 2
		}
		if p.mode == .goops_low_checked_get {
			container_store_validated(mut m.stack, base, vm.goops.virtual_read)
			container_store_validated(mut m.stack, base + 1, slot.virtual_getter)
			m.push(object)
			m.push(slot.metadata.name)
			return 3
		}
		container_store_validated(mut m.stack, base, slot.virtual_getter)
		return 1
	}
	result := if setter {
		value := m.stack[base + 2]
		if slot.read_only && !vm.goops_unbound(vm.goops_slot_raw_read(object, slot)!) {
			return failure('cannot modify a read-only slot')
		}
		vm.goops_slot_write_validated(object, slot, value)!
	} else {
		value := vm.goops_slot_raw_read(object, slot)!
		if vm.goops_unbound(value) && p.mode == .goops_low_checked_get {
			return m.prepare_unbound_slot(vm, base, object, slot.metadata.name, slot.class_allocated)
		}
		if vm.goops_unbound(value) { vm.goops.unbound } else { value }
	}
	if tail {
		m.finish_call(result)
	} else {
		m.truncate(base + 1)
		container_store_validated(mut m.stack, base, result)
	}
	return 0
}

fn goops_low_accessors_native(mut vm VM, args []Value) !Value {
	check_arity('slot-accessors', args.len, 1, 1)!
	return vm.goops_make_low_accessors(args[0])
}

fn goops_share_slot_native(mut vm VM, args []Value) !Value {
	check_arity('share-slot', args.len, 2, 2)!
	goops_check_slot_value(args[1])!
	definition := vm.checked_goops_slot_mutation(args[0])!
	mut slot := definition.slot
	slot.class_allocated = true
	slot.virtual = false
	cell := unsafe { &Value(vcalloc(int(sizeof(Value)))) }
	unsafe { *cell = args[1] }
	slot.shared = cell
	return vm.goops_make_low_accessors(args[0])
}

fn goops_inherit_slot_native(mut vm VM, args []Value) !Value {
	check_arity('inherit-slot', args.len, 2, 2)!
	definition := vm.checked_goops_slot_mutation(args[0])!
	mut slot := definition.slot
	original := vm.goops_retained_slot(definition.allocation_owner, args[1])!.slot
	slot.class_allocated = original.class_allocated
	slot.virtual = original.virtual
	slot.shared = original.shared
	slot.virtual_getter = original.virtual_getter
	slot.virtual_setter = original.virtual_setter
	return vm.goops_make_low_accessors(args[0])
}

fn goops_static_slot_native(mut vm VM, args []Value) !Value {
	check_arity('static-slot?', args.len, 1, 1)!
	return boolean(vm.checked_goops_slot(args[0])!.native_field != .none)
}

fn goops_install_slot_native(mut vm VM, args []Value) !Value {
	check_arity('install-slot-access', args.len, 3, 3)!
	class := vm.checked_goops_class(args[0])!
	definition := vm.checked_goops_slot_mutation(args[1])!
	mut slot := definition.slot
	allocation := slot.metadata.allocation
	slot.class_allocated = allocation.tag == .keyword && allocation.text() in ['class', 'each-subclass']
	slot.each_subclass = allocation.tag == .keyword && allocation.text() == 'each-subclass'
	if args[2].tag == .integer {
		index := args[2].as_integer()!
		if index < 0 || index >= class.instance_fields {
			return failure('slot allocator returned an invalid index')
		}
		slot.instance_index = int(index)
		slot.virtual = false
		return vm.goops_make_low_accessors(args[1])
	}
	pair := proper_list_values(args[2])!
	if pair.len != 2 { return failure('slot allocator must return an index or getter/setter pair') }
	vm.check_callable_owner(pair[0])!
	vm.check_callable_owner(pair[1])!
	native := pair[0].tag == .procedure && pair[0].procedure_pointer().mode in [.goops_low_get, .goops_low_checked_get] && eqv(pair[0].procedure_pointer().env.slots[0], args[1])
	if !native {
		slot.virtual = true
		slot.virtual_getter = pair[0]
		slot.virtual_setter = pair[1]
	}
	return vm.goops_make_low_accessors(args[1])
}

fn (mut vm VM) goops_fast_make(args []Value) !(Value, bool) {
	if !vm.goops.protocols_ready || args.len == 0 || args[0].tag != .goops_class {
		return Value{}, false
	}
	if vm.goops.make_binding < 0 || !eqv(vm.globals[vm.goops.make_binding], vm.goops.make_instance) || !eqv(vm.globals[vm.goops.initialize_binding], vm.goops.initialize) || !eqv(vm.globals[vm.goops.allocate_binding], vm.goops.allocate_instance) {
		return Value{}, false
	}
	if vm.checked_goops_generic(vm.goops.make_instance)!.generation != vm.goops.make_generation || vm.checked_goops_generic(vm.goops.initialize)!.generation != vm.goops.initialize_generation || vm.checked_goops_generic(vm.goops.allocate_instance)!.generation != vm.goops.allocate_generation {
		return Value{}, false
	}
	class := vm.checked_goops_class(args[0])!
	if class.representation != .object || class.has_init_thunks { return Value{}, false }
	goops_check_initargs(args[1..], 'make')!
	object := vm.goops_allocate_object(class)!
	for index in 0 .. class.slots.len {
		slot := &class.slots[index]
		value := if slot.has_init_keyword {
			goops_initarg(args[1..], slot.init_keyword, vm.goops.unbound)
		} else {
			vm.goops.unbound
		}
		actual := if !vm.goops_unbound(value) {
			value
		} else if !slot.class_allocated && slot.has_init_value {
			slot.init_value
		} else {
			continue
		}
		if actual.tag == .multiple { return failure('slot initializer requires one value') }
		vm.goops_slot_write_validated(object, slot, actual)!
	}
	return object, true
}
