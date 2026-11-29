module scheme

import reader

enum FileMode as u8 {
	call_input
	call_output
	with_input
	with_output
	call_port
	collect_bytes
	collect_text
}

// Instruction-only bridges are independent of the allocation scope in which a
// file controller first runs. Each invocation still owns its extent and closure.
const file_enter_bridge_code = [
	Instruction{ op: .file_enter, origin: reader.no_node }
]!

const file_enter_bridge = Function{
	code:          unsafe { nil }
	capture_depth: 1
	instructions:  unsafe { static_bridge_instructions(&file_enter_bridge_code[0], file_enter_bridge_code.len) }
}

const file_leave_bridge_code = [
	Instruction{ op: .file_leave, origin: reader.no_node }
]!

const file_leave_bridge = Function{
	code:          unsafe { nil }
	capture_depth: 1
	instructions:  unsafe { static_bridge_instructions(&file_leave_bridge_code[0], file_leave_bridge_code.len) }
}

const file_call_bridge_code = [
	Instruction{ op: .local, a: 1, b: 1, origin: reader.no_node }
	Instruction{ op: .file_argument, origin: reader.no_node }
	Instruction{ op: .call, a: 1, origin: reader.no_node }
	Instruction{ op: .file_return, origin: reader.no_node }
]!

const file_call_bridge = Function{
	code:          unsafe { nil }
	capture_depth: 1
	instructions:  unsafe { static_bridge_instructions(&file_call_bridge_code[0], file_call_bridge_code.len) }
}

const file_input_bridge_code = [
	Instruction{ op: .file_parameterize, origin: reader.no_node }
	Instruction{ op: .file_return, a: 1, origin: reader.no_node }
]!

const file_input_bridge = Function{
	code:          unsafe { nil }
	capture_depth: 1
	slot_count:    4
	instructions:  unsafe { static_bridge_instructions(&file_input_bridge_code[0], file_input_bridge_code.len) }
}

const file_output_bridge_code = [
	Instruction{ op: .file_parameterize, a: 1, origin: reader.no_node }
	Instruction{ op: .file_return, a: 1, origin: reader.no_node }
]!

const file_output_bridge = Function{
	code:          unsafe { nil }
	capture_depth: 1
	slot_count:    4
	instructions:  unsafe { static_bridge_instructions(&file_output_bridge_code[0], file_output_bridge_code.len) }
}

@[heap]
struct FileExtent {
	path       string
	mode       FileMode
	transcoder Value
mut:
	file     Value
	memory   Value
	returned bool
	binding  &PortBinding = unsafe { nil }
}

// Host entries can nest through native callbacks. Each actual wind entry owns
// its physical file context. Current-port selection uses ordinary parameter
// bindings; it is never saved in mutable file-controller activations.
@[heap]
struct PortBinding {
	previous        &PortBinding = unsafe { nil }
	previous_extent &PortBinding = unsafe { nil }
	extent          &FileExtent
	context         u64
}

fn (mut vm VM) install_file_controls() {
	for mode, name in ['call-with-input-file', 'call-with-output-file', 'with-input-from-file',
		'with-output-to-file', 'call-with-port'] {
		function := &Function{
			code:         unsafe { nil }
			params:       2
			slot_count:   5
			instructions: [bridge_instruction(.file_init, mode, 0),
				bridge_instruction(.wind_init, 0, 0), bridge_instruction(.wind_enter, 0, 0),
				bridge_instruction(.wind_leave, 0, 0), bridge_instruction(.wind_finish, 0, 0)]
		}
		vm.bind_global(name, procedure_value(&Procedure{ mode: .closure, name: name, owner: vm.owner, function: function }))
	}
}

// File controllers are cold; keep their allocation/setup out of instruction dispatch.
@[noinline]
fn (mut m Machine) init_file_control(mut vm VM, mode FileMode) ! {
	collect := mode in [.collect_bytes, .collect_text]
	path := if mode == .call_port || collect { '' } else { m.env.slots[0].as_string()! }
	if mode == .call_port {
		if m.env.slots[0].tag == .input_port {
			vm.input_owner(m.env.slots[0])!
		} else {
			vm.output_owner(m.env.slots[0])!
		}
	}
	callback := m.env.slots[if collect { 0 } else { 1 }]
	if !callback.is_callable() { return failure('file callback must be a procedure') }
	vm.check_callable_owner(callback)!
	if path.contains('\x00') { return failure('file name contains NUL') }
	mut options := boolean(false)
	if mode == .collect_bytes {
		rest := m.env.slots[1]
		count := rest.list_length()!
		check_arity('call-with-bytevector-output-port', count + 1, 1, 2)!
		if count == 1 { options = rest.pair_pointer().car }
		checked_optional_transcoder(options)!
	}
	extent := &FileExtent{
		path:       path
		mode:       mode
		transcoder: options
		file:       if mode == .call_port {
			m.env.slots[0]
		} else {
			unspecified()
		}
	}
	scope := &Environment{ slots: [payload_value(.file_extent, extent), callback], escaped: true }
	body := if mode in [.call_input, .call_output, .call_port, .collect_bytes, .collect_text] {
		&file_call_bridge
	} else if mode == .with_input {
		&file_input_bridge
	} else {
		&file_output_bridge
	}
	for index, function in [&file_enter_bridge, body, &file_leave_bridge] {
		m.env.slots[index] = procedure_value(&Procedure{ mode: .closure, owner: vm.owner, function: function, env: scope })
	}
}

fn (m &Machine) file_extent() &FileExtent {
	return unsafe { &FileExtent(m.env.parent.slots[0].pointer()) }
}

// File controllers are cold; keep their allocation/setup out of instruction dispatch.
@[noinline]
fn (mut m Machine) enter_file_control(mut vm VM) ! {
	mut extent := m.file_extent()
	// Open only on the first actual entry. Reentry through a saved continuation
	// refers to the same port. call-with-file keeps it open on escape; a
	// prior real callback return or the optional with-file policy may close it.
	if extent.file.tag == .unspecified {
		if extent.mode in [.collect_bytes, .collect_text] {
			extent.memory = vm.memory_output_port(extent.mode == .collect_bytes)!
			extent.file = if extent.mode == .collect_bytes {
				maybe_transcode(mut vm, extent.memory, extent.transcoder)!
			} else {
				extent.memory
			}
		} else {
			extent.file = if extent.mode in [.call_input, .with_input] {
				vm.open_input_file(extent.path)!
			} else {
				vm.open_output_file(extent.path)!
			}
		}
	}
	extent.returned = false
	mut state := vm.port_state()
	binding := &PortBinding{ previous: state.bindings, previous_extent: extent.binding, extent: extent, context: m.context }
	extent.binding = binding
	state.bindings = binding
	m.finish_call(unspecified())
}

fn (mut vm VM) leave_file_binding(binding &PortBinding, close_file bool) ! {
	mut state := vm.port_state()
	mut extent := binding.extent
	state.bindings = binding.previous
	extent.binding = binding.previous_extent
	if !close_file { return }
	vm.close_port(extent.file)!
}

// File controllers are cold; keep their allocation/setup out of instruction dispatch.
@[noinline]
fn (mut m Machine) leave_file_control(mut vm VM) ! {
	binding := m.file_extent().binding
	// This is private bridge state, inaccessible to Scheme code. Every entered
	// extent leaves in stack order, including wind transfers between entries.
	if isnil(binding) || isnil(vm.ports) || voidptr(vm.ports.bindings) != voidptr(binding) || binding.context != m.context {
		return failure('invalid file extent state')
	}
	close_file := binding.extent.returned || binding.extent.mode in [.with_input, .with_output]
	if close_file && !isnil(custom_port_resource(binding.extent.file)) {
		vm.leave_file_binding(binding, false)!
		m.tail_custom_port_close(mut vm, binding.extent.file)!
		return
	}
	vm.leave_file_binding(binding, close_file)!
	m.finish_call(unspecified())
}

fn (mut vm VM) cleanup_file_context(context u64) {
	if isnil(vm.ports) { return }
	for !isnil(vm.ports.bindings) && vm.ports.bindings.context == context {
		// Ordinary errors do not run Scheme after callbacks. File controllers
		// still restore host state and close descriptors at the entry boundary.
		// Preserve the original failure if cleanup encounters a second I/O error.
		// An abandoned Scheme callback has no native stack to resume. Match
		// nonreturning call-with-port: restore the binding without invoking close.
		binding := vm.ports.bindings
		vm.leave_file_binding(binding, isnil(custom_port_resource(binding.extent.file))) or {}
	}
}

@[noinline]
fn (mut m Machine) return_file_body(mut vm VM, parameterized bool) ! {
	mut extent := m.file_extent()
	extent.returned = true
	if extent.mode in [.collect_bytes, .collect_text] {
		m.pop_value()
		m.finish_call(vm.memory_output_result(extent.memory, extent.file, false)!)
		return
	}
	if parameterized { m.finish_parameter_bindings(1) } else { m.finish_call(m.pop_value()) }
}

// Put with-file selection in the ordinary parameter wind chain. Captured
// continuations retain the same mutable location, and reentry restores it using
// the existing parameter-context wind markers rather than VM-global saves.
@[direct_array_access]
fn (mut m Machine) parameterize_file_body(mut vm VM, index int) ! {
	m.env.slots[0] = vm.port_parameters[index]
	m.env.slots[1] = m.file_extent().file
	m.env.slots[2] = m.env.parent.slots[1]
	m.install_parameter_bindings(mut vm, 1)!
}
