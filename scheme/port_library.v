module scheme

const port_native_descriptors = [
	NativeDescriptor{'open-input-file', port_open_input}
	NativeDescriptor{'open-output-file', port_open_output}
	NativeDescriptor{'input-port?', port_inputp}
	NativeDescriptor{'output-port?', port_outputp}
	NativeDescriptor{'eof-object?', port_eofp}
	NativeDescriptor{'close-input-port', port_close_input}
	NativeDescriptor{'close-output-port', port_close_output}
	NativeDescriptor{'read-char', port_read_char}
	NativeDescriptor{'read', port_read}
	NativeDescriptor{'char-ready?', port_char_ready}
	NativeDescriptor{'peek-char', port_peek_char}
	NativeDescriptor{'write', port_write}
	NativeDescriptor{'write-shared', port_write_shared}
	NativeDescriptor{'write-simple', port_write_simple}
	NativeDescriptor{'display', port_display}
	NativeDescriptor{'newline', port_newline}
	NativeDescriptor{'write-char', port_write_char},
]!

fn (mut vm VM) install_port_primitives() {
	vm.install_file_controls()
	vm.install_port_parameters()
	vm.install_text_port_primitives()
	vm.install_binary_port_primitives()
	vm.install_get_put_ports()
	vm.install_position_ports()
	vm.install_custom_port_constructors()
	for index in 0 .. port_native_descriptors.len {
		entry := &port_native_descriptors[index]
		vm.bind_global(entry.name, vm.port_native_procedure(entry))
	}
}

fn port_inputp(mut _vm VM, args []Value) !Value {
	check_arity('input-port?', args.len, 1, 1)!
	return boolean(args[0].tag in [.input_port, .input_output_port])
}

fn port_outputp(mut _vm VM, args []Value) !Value {
	check_arity('output-port?', args.len, 1, 1)!
	return boolean(args[0].tag in [.output_port, .input_output_port])
}

fn port_eofp(mut _vm VM, args []Value) !Value {
	check_arity('eof-object?', args.len, 1, 1)!
	return boolean(args[0].tag == .eof)
}

fn port_close_input(mut vm VM, args []Value) !Value {
	check_arity('close-input-port', args.len, 1, 1)!
	vm.close_input_port(args[0])!
	return unspecified()
}

fn port_close_output(mut vm VM, args []Value) !Value {
	check_arity('close-output-port', args.len, 1, 1)!
	vm.close_output_port(args[0])!
	return unspecified()
}

fn port_read_char(mut vm VM, args []Value) !Value {
	check_arity('read-char', args.len, 0, 1)!
	return vm.port_character(if args.len == 0 { vm.current_input_value()! } else { args[0] }, true)
}

fn port_peek_char(mut vm VM, args []Value) !Value {
	check_arity('peek-char', args.len, 0, 1)!
	return vm.port_character(if args.len == 0 { vm.current_input_value()! } else { args[0] }, false)
}

fn port_write(mut vm VM, args []Value) !Value {
	check_arity('write', args.len, 1, 2)!
	target := if args.len == 1 { vm.current_output_value()! } else { args[1] }
	mut port := vm.checked_text_output(target)!
	port.write_text(write(args[0])!)!
	return unspecified()
}

fn port_display(mut vm VM, args []Value) !Value {
	check_arity('display', args.len, 1, 2)!
	target := if args.len == 1 { vm.current_output_value()! } else { args[1] }
	mut port := vm.checked_text_output(target)!
	match args[0].tag {
		.string { port.write_text(args[0].text())! }
		.character { port.write_character(u32(args[0].whole()))! }
		else { port.write_text(display(args[0])!)! }
	}
	return unspecified()
}

fn port_newline(mut vm VM, args []Value) !Value {
	check_arity('newline', args.len, 0, 1)!
	target := if args.len == 0 { vm.current_output_value()! } else { args[0] }
	mut port := vm.checked_text_output(target)!
	port.write_text('\n')!
	return unspecified()
}

fn port_write_char(mut vm VM, args []Value) !Value {
	check_arity('write-char', args.len, 1, 2)!
	c := u32(args[0].as_character()!)
	target := if args.len == 1 { vm.current_output_value()! } else { args[1] }
	mut port := vm.checked_text_output(target)!
	port.write_character(c)!
	return unspecified()
}

fn (mut port OutputPort) write_character(c u32) ! {
	mut bytes := [4]u8{}
	width := if c < 0x80 {
		bytes[0] = u8(c)
		1
	} else if c < 0x800 {
		bytes[0] = u8(0xc0 | (c >> 6))
		bytes[1] = u8(0x80 | (c & 0x3f))
		2
	} else if c < 0x10000 {
		bytes[0] = u8(0xe0 | (c >> 12))
		bytes[1] = u8(0x80 | ((c >> 6) & 0x3f))
		bytes[2] = u8(0x80 | (c & 0x3f))
		3
	} else {
		bytes[0] = u8(0xf0 | (c >> 18))
		bytes[1] = u8(0x80 | ((c >> 12) & 0x3f))
		bytes[2] = u8(0x80 | ((c >> 6) & 0x3f))
		bytes[3] = u8(0x80 | (c & 0x3f))
		4
	}
	// The Writer consumes this borrowed stack range before returning, including
	// any short-write retries; no character string or byte array is allocated.
	port.write_bytes(unsafe { (&u8(bytes)).vbytes(width) })!
}

fn port_write_shared(mut vm VM, args []Value) !Value {
	return port_write_graph(mut vm, args, true)
}

fn port_write_simple(mut vm VM, args []Value) !Value {
	return port_write_graph(mut vm, args, false)
}

fn port_write_graph(mut vm VM, args []Value, shared bool) !Value {
	check_arity(if shared { 'write-shared' } else { 'write-simple' }, args.len, 1, 2)!
	target := if args.len == 1 { vm.current_output_value()! } else { args[1] }
	mut port := vm.checked_text_output(target)!
	text := if shared { write_shared(args[0])! } else { write_simple(args[0])! }
	port.write_text(text)!
	return unspecified()
}
