module scheme

// Default wrappers and their descriptors share the stable identity owner's
// lifetime. First access can occur in a shorter caller arena without publishing
// that arena's storage. They do not retain the VM or any Scheme callback.
struct StandardPorts {
mut:
	streams [3]PortFileStream
	input   InputPort = InputPort{ owner: unsafe { nil } }
	outputs [2]OutputPort
}

// Canonical parameter objects are retained independently of their public names.
// Default stdio wrappers are created on first use, keeping VM construction free
// of file/port state. The private marker cannot be constructed by Scheme code.
fn (mut vm VM) install_port_parameters() {
	for index, name in ['current-input-port', 'current-output-port', 'current-error-port'] {
		converter := procedure_value(&Procedure{
			mode:   .native
			name:   name
			owner:  vm.owner
			native: if index == 0 { convert_input_port } else { convert_output_port }
		})
		parameter := parameter_value(Value{ tag: .port_default, bits: ValueBits{ whole: index } }, converter, vm.owner)
		vm.port_parameters[index] = parameter
		vm.bind_global(name, parameter)
	}
}

fn convert_input_port(mut vm VM, args []Value) !Value {
	check_arity('current-input-port', args.len, 1, 1)!
	vm.input_owner(args[0])!
	return args[0]
}

fn convert_output_port(mut vm VM, args []Value) !Value {
	check_arity('current output/error port', args.len, 1, 1)!
	vm.output_owner(args[0])!
	return args[0]
}

@[direct_array_access]
fn (mut vm VM) default_port(index int) !Value {
	mut storage := parameter_storage(vm.port_parameters[index])
	if storage.slots[0].tag != .port_default { return storage.slots[0] }
	vm.port_state()
	mut state := &vm.owner.stdio
	stream := vm.standard_stream(index)
	if index == 0 {
		state.input = InputPort{ owner: vm.owner, source: stream, read_size: 1, file: &stream.file, file_backed: true }
		unsafe { state.input.buffer.flags.set(.noslices) }
		value := payload_value(.input_port, &state.input)
		storage.slots[0] = value
	} else {
		state.outputs[index - 1] = OutputPort{ owner: vm.owner, sink: stream, file: &stream.file, file_backed: true }
		value := payload_value(.output_port, &state.outputs[index - 1])
		storage.slots[0] = value
	}
	return storage.slots[0]
}

@[direct_array_access]
fn (mut vm VM) current_port_value(index int) !Value {
	parameter := vm.port_parameters[index].procedure_pointer()
	binding := find_parameter_binding(vm.parameter_context(), parameter)
	if !isnil(binding) { return binding.value }
	value := parameter.env.slots[0]
	return if value.tag == .port_default { vm.default_port(index)! } else { value }
}

// Host setters update the visible dynamic location, just like calling its
// parameter procedure. Outside evaluation they update the default selection.
@[direct_array_access]
fn (mut vm VM) set_port_value(index int, value Value) {
	vm.port_state()
	parameter := vm.port_parameters[index]
	mut binding := find_parameter_binding(vm.parameter_context(), parameter.procedure_pointer())
	if isnil(binding) {
		mut storage := parameter_storage(parameter)
		storage.slots[0] = value
	} else {
		binding.value = value
	}
}

pub fn (mut vm VM) current_error_port() !Value {
	vm.ready()!
	return vm.current_port_value(2)
}

pub fn (mut vm VM) set_error_port(value Value) ! {
	vm.ready()!
	vm.output_owner(value)!
	vm.set_port_value(2, value)
}
