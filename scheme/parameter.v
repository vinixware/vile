module scheme

import reader

// Binding locations are shared with captured continuations. The linked context
// itself is persistent: entering/leaving an extent only changes Machine's head.
@[heap]
struct ParameterBinding {
	parent    &ParameterBinding = unsafe { nil }
	parameter &Procedure
mut:
	value Value
}

struct ParameterRef {
	value &ParameterBinding = unsafe { nil }
}

fn parameter_binding_pointer(value Value) &ParameterBinding {
	return unsafe { &ParameterBinding(value.pointer()) }
}

@[direct_array_access]
fn (vm &VM) parameter_context() &ParameterBinding {
	return if vm.active.len > 0 { vm.active[vm.active.len - 1].parameters } else { unsafe { nil } }
}

fn (m &Machine) parameter_binding(parameter &Procedure) &ParameterBinding {
	return find_parameter_binding(m.parameters, parameter)
}

fn find_parameter_binding(context &ParameterBinding, parameter &Procedure) &ParameterBinding {
	mut cursor := ParameterRef{context}
	for !isnil(cursor.value) {
		if voidptr(cursor.value.parameter) == voidptr(parameter) { return cursor.value }
		cursor = ParameterRef{cursor.value.parent}
	}
	return unsafe { nil }
}

// Parameter procedures have exactly two private storage slots; apply checks
// their tag, owner, and arity before reaching either accessor.
@[direct_array_access]
fn (m &Machine) parameter_value(parameter &Procedure) Value {
	binding := m.parameter_binding(parameter)
	return if isnil(binding) { parameter.env.slots[0] } else { binding.value }
}

fn parameter_storage(parameter Value) &Environment {
	return parameter.procedure_pointer().env
}

@[direct_array_access]
fn (m &Machine) set_parameter(parameter Value, value Value) {
	mut binding := m.parameter_binding(parameter.procedure_pointer())
	if isnil(binding) {
		mut storage := parameter_storage(parameter)
		storage.slots[0] = value
	} else {
		binding.value = value
	}
}

fn single_parameter_value(value Value) !Value {
	if value.tag == .multiple { return failure('parameter requires one value') }
	return value
}

fn parameter_value(initial Value, converter Value, owner &Owner) Value {
	return procedure_value(&Procedure{
		mode:  .parameter
		name:  'parameter'
		owner: owner
		env:   &Environment{ slots: [initial, converter] }
	})
}

fn (mut vm VM) install_parameter_primitive() {
	constructor := &Function{
		code:         unsafe { nil }
		params:       1
		rest:         true
		slot_count:   2
		instructions: [bridge_instruction(.parameter_create, 0, 0),
			bridge_instruction(.parameter_created, 0, 0)]
	}
	vm.bind_global('make-parameter', procedure_value(&Procedure{ mode: .closure, name: 'make-parameter', owner: vm.owner, function: constructor }))
	setter := &Function{
		code:         unsafe { nil }
		params:       2
		slot_count:   2
		instructions: [bridge_instruction(.parameter_set, 0, 0),
			bridge_instruction(.parameter_assigned, 0, 0)]
	}
	vm.parameter_setter = procedure_value(&Procedure{ mode: .closure, name: 'parameter', owner: vm.owner, function: setter })
}

@[direct_array_access]
fn (mut m Machine) create_parameter(mut vm VM) ! {
	initial := single_parameter_value(m.env.slots[0])!
	rest := m.env.slots[1]
	if rest.tag == .nil {
		m.finish_call(parameter_value(initial, unspecified(), vm.owner))
		return
	}
	pair := rest.pair_pointer()
	if pair.cdr.tag != .nil { return failure('make-parameter expects one or two arguments') }
	converter := pair.car
	if !converter.is_callable() { return failure('parameter converter must be a procedure') }
	vm.check_callable_owner(converter)!
	m.push(converter)
	m.push(initial)
	m.apply(mut vm, 1, false)!
}

@[direct_array_access]
fn (mut m Machine) created_parameter(owner &Owner) ! {
	result := single_parameter_value(m.pop_value())!
	converter := m.env.slots[1].pair_pointer().car
	m.finish_call(parameter_value(result, converter, owner))
}

@[direct_array_access]
fn (mut m Machine) convert_parameter_assignment(mut vm VM) ! {
	parameter := m.env.slots[0].procedure_pointer()
	m.push(parameter.env.slots[1])
	m.push(single_parameter_value(m.env.slots[1])!)
	m.apply(mut vm, 1, false)!
}

@[direct_array_access]
fn (mut m Machine) assign_parameter() ! {
	value := single_parameter_value(m.pop_value())!
	m.set_parameter(m.env.slots[0], value)
	m.finish_call(unspecified())
}

fn (mut b Builder) parameterize_form(nodes []reader.NodeId, tail bool, origin reader.NodeId) ! {
	check_arity('parameterize', nodes.len - 1, 2, -1)!
	bindings := b.code.nodes(nodes[1])!
	if bindings.len == 0 {
		b.make_closure(b.child([], '', nodes[2..], tail), origin)
		b.application(0, tail, origin)
		return
	}
	count := bindings.len
	mut instructions := [bridge_instruction(.parameter_init, count, 0)]
	for i in 0 .. count {
		instructions << bridge_instruction(.parameter_convert, i * 2, 0)
		instructions << bridge_instruction(.parameter_converted, i * 2, 0)
	}
	instructions << bridge_instruction(.parameter_install, count, 0)
	instructions << bridge_instruction(.parameter_finish, count, 0)
	bridge := &Function{ code: unsafe { nil }, params: count * 2 + 1, slot_count: count * 2 + 2, instructions: instructions }
	b.make_closure(bridge, origin)
	for id in bindings {
		parts := b.code.nodes(id)!
		if parts.len != 2 {
			return failure('each parameterize binding needs a parameter and value')
		}
		b.expression(parts[0], false)
		b.expression(parts[1], false)
	}
	b.make_closure(b.child([], '', nodes[2..], tail), origin)
	b.application(count * 2 + 1, tail, origin)
}

@[direct_array_access]
fn (m &Machine) validate_parameter_bindings(mut vm VM, count int) ! {
	for i in 0 .. count {
		parameter := m.env.slots[i * 2]
		if parameter.tag != .procedure || parameter.procedure_pointer().mode != .parameter {
			return failure('parameterize needs parameter objects')
		}
		if voidptr(parameter.procedure_pointer().owner) != voidptr(vm.owner) {
			return failure('parameter belongs to another VM')
		}
		single_parameter_value(m.env.slots[i * 2 + 1])!
	}
}

@[direct_array_access]
fn (mut m Machine) convert_parameter_binding(mut vm VM, index int) ! {
	converter := m.env.slots[index].procedure_pointer().env.slots[1]
	if converter.tag == .unspecified {
		m.ip++
		return
	}
	m.push(converter)
	m.push(m.env.slots[index + 1])
	m.apply(mut vm, 1, false)!
}

@[direct_array_access]
fn (mut m Machine) converted_parameter_binding(index int) ! {
	value := single_parameter_value(m.pop_value())!
	if m.env.escaped { m.detach_bridge() }
	m.env.slots[index + 1] = value
}

@[direct_array_access]
fn (mut m Machine) install_parameter_bindings(mut vm VM, count int) ! {
	if m.env.escaped { m.detach_bridge() }
	mut inside := m.parameters
	for i in 0 .. count {
		inside = &ParameterBinding{ parent: inside, parameter: m.env.slots[i * 2].procedure_pointer(), value: m.env.slots[i * 2 + 1] }
	}
	frame := &WindFrame{
		parent: m.wind
		depth:  if isnil(m.wind) { 1 } else { m.wind.depth + 1 }
		before: payload_value(.parameter_context, inside)
		after:  payload_value(.parameter_context, m.parameters)
	}
	body := m.env.slots[count * 2]
	for i in 0 .. count * 2 + 1 { m.env.slots[i] = unspecified() }
	m.env.slots[count * 2 + 1] = payload_value(.wind_frame, frame)
	m.parameters = inside
	m.wind = frame
	m.push(body)
	m.apply(mut vm, 0, false)!
}

@[direct_array_access]
fn (mut m Machine) finish_parameter_bindings(count int) {
	result := m.pop_value()
	frame := wind_pointer(m.env.slots[count * 2 + 1])
	m.parameters = parameter_binding_pointer(frame.after)
	m.wind = frame.parent
	m.finish_call(result)
}
