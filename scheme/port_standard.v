module scheme

import os

const standard_binary_port_names = 'standard-input-port standard-output-port standard-error-port'

const standard_binary_port_descriptors = [
	NativeDescriptor{'standard-input-port', port_standard_input}
	NativeDescriptor{'standard-output-port', port_standard_output}
	NativeDescriptor{'standard-error-port', port_standard_error},
]!

fn (mut vm VM) install_standard_binary_ports() {
	for i in 0 .. standard_binary_port_descriptors.len {
		entry := &standard_binary_port_descriptors[i]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .native, owner: vm.owner, name: entry.name, native: entry.callback }))
	}
}

// Stable owner storage is shared by fresh wrappers and the ordinary default
// ports. It contains only process stdio descriptors, never caller-arena buffers.
fn (mut vm VM) standard_stream(index int) &PortFileStream {
	mut stream := &vm.owner.stdio.streams[index]
	if !stream.file.is_opened {
		stream.file = match index {
			0 { os.stdin() }
			1 { os.stdout() }
			else { os.stderr() }
		}
	}
	return stream
}

// Each wrapper owns its lookahead and closed state. Shared C stdio read-ahead
// stays coherent when binary and default textual wrappers alternate reads.
pub fn (mut vm VM) standard_input_port() !Value {
	vm.ready()!
	$if windows {
		return vm.windows_standard_input()
	} $else {
		return vm.input_port(vm.standard_stream(0), binary: true, read_size: 1)
	}
}

pub fn (mut vm VM) standard_output_port() !Value {
	return vm.standard_output_value(1)
}

pub fn (mut vm VM) standard_error_port() !Value {
	return vm.standard_output_value(2)
}

fn (mut vm VM) standard_output_value(index int) !Value {
	vm.ready()!
	$if windows {
		return vm.windows_standard_output(index)
	} $else {
		return vm.output_port(vm.standard_stream(index), binary: true)
	}
}

fn port_standard_input(mut vm VM, args []Value) !Value {
	check_arity('standard-input-port', args.len, 0, 0)!
	return vm.standard_input_port()
}

fn port_standard_output(mut vm VM, args []Value) !Value {
	check_arity('standard-output-port', args.len, 0, 0)!
	return vm.standard_output_port()
}

fn port_standard_error(mut vm VM, args []Value) !Value {
	check_arity('standard-error-port', args.len, 0, 0)!
	return vm.standard_error_port()
}
