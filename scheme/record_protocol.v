module scheme

import reader

const record_parent_bridge_code = [
	Instruction{ op: .record_parent_prepare, origin: reader.no_node }
	Instruction{ op: .call, a: 1, origin: reader.no_node }
	Instruction{ op: .record_parent_apply, origin: reader.no_node }
]!

const record_parent_bridge = Function{
	code:         unsafe { nil }
	params:       3
	slot_count:   3
	instructions: unsafe { static_bridge_instructions(&record_parent_bridge_code[0], record_parent_bridge_code.len) }
}

fn (mut vm VM) install_record_primitives() {
	function := &Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: [
			bridge_instruction(.record_prepare, 0, 0),
			bridge_instruction(.call, 1, 0),
			bridge_instruction(.record_prepared, 0, 0),
		]
	}
	vm.bind_global('record-constructor', procedure_value(&Procedure{ owner: vm.owner, mode: .closure, name: 'record-constructor', function: function }))
	for index in 0 .. record_native_descriptors.len {
		entry := &record_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ owner: vm.owner, mode: .native, name: entry.name, native: entry.callback }))
	}
}

fn (mut vm VM) record_factory_value() Value {
	index := (*vm.bindings)['record-constructor'] or { panic('missing record constructor factory') }
	return vm.standard_original[index] or { vm.globals[index] }
}

fn (mut vm VM) record_parent_driver() Value {
	mut state := vm.record_runtime()
	if state.parent_driver.tag == .procedure { return state.parent_driver }
	value := procedure_value(&Procedure{ owner: vm.owner, mode: .closure, name: 'record initializer', function: &record_parent_bridge })
	if v_arena_current() == vm.allocation_owner { state.parent_driver = value }
	return value
}

// These environments are immutable closure data, never reusable activations.
// The parent chain holds owned own-field segments; borrowed operand views never escape.
fn record_seed(owner &Owner, cd Value, target Value, suffix &Environment) Value {
	return record_procedure(owner, .record_seed, 'record initializer', &Environment{
		parent:  suffix
		slots:   [
			cd,
			target,
		]
		escaped: true
	})
}

fn record_one_field_values(args []Value) ! {
	for value in args {
		if value.tag == .multiple { return failure('record field requires one value') }
	}
}

fn new_r6_record(target &RecordType, prefix []Value, own_type &RecordType, own []Value, suffix &Environment) !Value {
	record_one_field_values(prefix)!
	record_one_field_values(own)!
	count := record_total_fields(target)
	offset := record_field_offset()
	data := unsafe { vcalloc(offset + count * int(sizeof(Value))) }
	fields := if count == 0 { unsafe { &Value(nil) } } else { unsafe { &Value(data + offset) } }
	mut record := unsafe { &Record(data) }
	unsafe { *record = Record{ record_type: target, fields: fields } }
	for index, value in prefix {
		unsafe { fields[index] = value }
	}
	if !isnil(own_type) {
		start := record_own_offset(own_type)
		for index, value in own {
			unsafe { fields[start + index] = value }
		}
	}
	mut segment := EnvironmentRef{suffix}
	for !isnil(segment.value) {
		rtd := segment.value.slots[0].record_type_pointer()
		start := record_own_offset(rtd)
		for index in 1 .. segment.value.slots.len {
			unsafe { fields[start + index - 1] = segment.value.slots[index] }
		}
		segment = EnvironmentRef{segment.value.parent}
	}
	return payload_value(.record, record)
}

fn record_seed_call(mut vm VM, procedure &Procedure, args []Value) !Value {
	cd := vm.record_checked_cd(procedure.env.slots[0])!
	if cd.custom && !isnil(record_parent(cd.rtd)) {
		record_one_field_values(args)!
		mut slots := []Value{len: args.len + 2}
		slots[0] = procedure.env.slots[0]
		slots[1] = procedure.env.slots[1]
		for index, value in args { slots[index + 2] = value }
		return record_procedure(vm.owner, .record_partial, 'record initializer', &Environment{ slots: slots, parent: procedure.env.parent, escaped: true })
	}
	check_arity('record initializer', args.len, record_total_fields(cd.rtd), record_total_fields(cd.rtd))!
	return new_r6_record(procedure.env.slots[1].record_type_pointer(), args, unsafe { nil }, [], procedure.env.parent)
}

fn (mut m Machine) prepare_record(mut vm VM) ! {
	cd_value := m.env.slots[0]
	cd := vm.record_checked_cd(cd_value)!
	seed := record_seed(vm.owner, cd_value, payload_value(.record_type, cd.rtd), unsafe { nil })
	if cd.custom {
		m.push(cd.protocol)
		m.push(seed)
	} else {
		m.push(seed)
		m.ip++
	}
}

fn record_protocol_result(mut vm VM, value Value) !Value {
	if !value.is_callable() {
		return failure('record protocol must return one constructor procedure')
	}
	vm.check_callable_owner(value)!
	return value
}

fn (mut m Machine) prepare_record_parent() {
	m.push(m.env.slots[1])
	m.push(m.env.slots[0])
}

fn (mut m Machine) apply_record_parent(mut vm VM) ! {
	constructor := record_protocol_result(mut vm, m.pop_value())!
	partial := m.env.slots[2].procedure_pointer()
	count := partial.env.slots.len - 2
	m.push(constructor)
	for index in 2 .. partial.env.slots.len { m.push(partial.env.slots[index]) }
	m.apply(mut vm, count, true)!
}

// Return true only when a callback bridge replaced this call; a default parent
// constructs directly with the borrowed own-field arguments and one instance.
fn (mut m Machine) apply_record_partial(mut vm VM, procedure &Procedure, call_base int, argc int, tail bool) !bool {
	cd := vm.record_checked_cd(procedure.env.slots[0])!
	check_arity('record initializer', argc, cd.rtd.spec.fields.len, cd.rtd.spec.fields.len)!
	args := m.arguments(call_base + 1)
	record_one_field_values(args)!
	if isnil(cd.parent) || !cd.parent.custom {
		prefix_count := record_total_fields(record_parent(cd.rtd))
		check_arity('record parent initializer', procedure.env.slots.len - 2, prefix_count, prefix_count)!
		value := new_r6_record(procedure.env.slots[1].record_type_pointer(), unsafe { procedure.env.slots[2..] }, cd.rtd, args, procedure.env.parent)!
		if tail {
			m.finish_call(value)
		} else {
			m.truncate(call_base + 1)
			m.stack[call_base] = value
		}
		return false
	}
	mut fields := []Value{len: args.len + 1}
	fields[0] = payload_value(.record_type, cd.rtd)
	for index, value in args { fields[index + 1] = value }
	segment := &Environment{ parent: procedure.env.parent, slots: fields, escaped: true }
	seed := record_seed(vm.owner, payload_value(.record_constructor_descriptor, cd.parent), procedure.env.slots[1], segment)
	driver := vm.record_parent_driver()
	m.enter_bridge(vm, tail)!
	m.truncate(call_base)
	m.push(driver)
	m.push(seed)
	m.push(cd.parent.protocol)
	m.push(procedure_value(procedure))
	return true
}
