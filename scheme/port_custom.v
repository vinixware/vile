module scheme

import reader

// Scheme resources are deliberately separate from synchronous host Readers and
// Writers. Their callbacks must return to the running Machine's bridge.
@[heap]
struct CustomPortResource {
	id           string
	read         Value
	write        Value
	get_position Value
	set_position Value
	close        Value
mut:
	text_view       Value
	view_start      int
	view_count      int
	view_revision   u64
	replay_active   bool
	replay_tail     []u8
	cursor_lease    &CustomPortLease = unsafe { nil }
	cursor_epoch    u64
	read_buffer     Value
	closed          bool
	active          &CustomPortLease = unsafe { nil }
	active_context  u64
	input_adapter   &CustomTranscodedInput  = unsafe { nil }
	output_adapter  &CustomTranscodedOutput = unsafe { nil }
	duplex          &InputOutputPort        = unsafe { nil }
	close_attempted bool
	io_lease        &CustomPortLease = unsafe { nil }
	io_epoch        u64
	binary_position Value
	text_cursor     &CustomTextCursor = unsafe { nil }
}

struct CustomPortOutput {
	resource &CustomPortResource
}

fn (_ &CustomPortOutput) write(_bytes []u8) !int {
	return failure('Scheme port operation needs the resumable I/O driver')
}

enum PortIoOperation {
	write_u8
	put_u8
	write_bytes
	put_bytes
	close_output
	close_any
	get_position
	set_position
	read_u8
	peek_u8
	get_u8
	lookahead_u8
	read_bytes
	get_bytes
	read_into
	get_into
	read_some
	read_all
	input_eof
	close_input
	read_char
	peek_char
	get_char
	lookahead_char
	read_text
	get_text
	text_all
	read_line
	get_line
	text_into
	write_char
	put_char
	write_text
	put_text
	display_text
	write_datum
	write_shared
	write_simple
	put_datum
	newline
	read_datum
	get_datum
	flush_output
}

const custom_binary_output_name = 'make-custom-binary-output-port'
const custom_port_names = 'make-custom-binary-input-port make-custom-binary-output-port make-custom-binary-input/output-port make-custom-textual-input-port make-custom-textual-output-port make-custom-textual-input/output-port'

fn (mut vm VM) install_custom_port_constructors() {
	vm.install_custom_text_constructors()
	vm.bind_global(custom_binary_input_name, procedure_value(&Procedure{ mode: .native, name: custom_binary_input_name, owner: vm.owner, native: custom_binary_input }))
	vm.bind_global(custom_binary_output_name, procedure_value(&Procedure{
		mode:   .native
		name:   custom_binary_output_name
		owner:  vm.owner
		native: custom_binary_output
	}))
	vm.install_custom_combined_constructors()
}

fn (vm &VM) check_custom_port_callback(value Value, optional bool) ! {
	if optional && value.tag == .boolean && !value.is_true() { return }
	if !value.is_callable() {
		return failure('custom port callback must be a procedure or optional #f')
	}
	vm.check_callable_owner(value)!
}

fn custom_binary_output(mut vm VM, args []Value) !Value {
	check_arity(custom_binary_output_name, args.len, 5, 5)!
	return vm.make_custom_binary_output_port(args[0].as_string()!, args[1], args[2], args[3], args[4])
}

pub fn (mut vm VM) make_custom_binary_output_port(id string, write_callback Value, get_position Value, set_position Value, close Value) !Value {
	vm.ready()!
	vm.check_custom_port_callback(write_callback, false)!
	vm.check_custom_port_callback(get_position, true)!
	vm.check_custom_port_callback(set_position, true)!
	vm.check_custom_port_callback(close, true)!
	resource := &CustomPortResource{ id: id, write: write_callback, get_position: get_position, set_position: set_position, close: close }
	return vm.output_port(&CustomPortOutput{ resource: resource }, binary: true)
}

fn custom_output_resource(value Value) &CustomPortResource {
	if value.tag in [.output_port, .input_output_port] {
		port := value.output_pointer()
		if port.sink is CustomPortOutput { return port.sink.resource }
		if port.sink is CustomTranscodedOutput { return port.sink.resource }
	}
	return unsafe { nil }
}

// Only I/O bindings use this mode; ordinary native calls incur no new branch.
// Its function is also the real continuation bridge, with the operation code in
// the entry instruction. Every instruction table has process lifetime.
fn (vm &VM) port_native_procedure(entry &NativeDescriptor) Value {
	index := match entry.name {
		'write-u8' { 0 }
		'put-u8' { 1 }
		'write-bytevector' { 2 }
		'put-bytevector' { 3 }
		'close-output-port' { 4 }
		'close-port' { 5 }
		'port-position' { 6 }
		'set-port-position!' { 7 }
		'read-u8' { 8 }
		'peek-u8' { 9 }
		'get-u8' { 10 }
		'lookahead-u8' { 11 }
		'read-bytevector' { 12 }
		'get-bytevector-n' { 13 }
		'read-bytevector!' { 14 }
		'get-bytevector-n!' { 15 }
		'get-bytevector-some' { 16 }
		'get-bytevector-all' { 17 }
		'port-eof?' { 18 }
		'close-input-port' { 19 }
		'read-char' { 20 }
		'peek-char' { 21 }
		'get-char' { 22 }
		'lookahead-char' { 23 }
		'read-string' { 24 }
		'get-string-n' { 25 }
		'get-string-all' { 26 }
		'read-line' { 27 }
		'get-line' { 28 }
		'get-string-n!' { 29 }
		'write-char' { 30 }
		'put-char' { 31 }
		'write-string' { 32 }
		'put-string' { 33 }
		'display' { 34 }
		'write' { 35 }
		'write-shared' { 36 }
		'write-simple' { 37 }
		'put-datum' { 38 }
		'newline' { 39 }
		'read' { 40 }
		'get-datum' { 41 }
		'flush-output-port' { 42 }
		else { -1 }
	}
	return procedure_value(&Procedure{
		mode:     if index < 0 { ProcedureKind.native } else { ProcedureKind.port_io }
		name:     entry.name
		owner:    vm.owner
		native:   entry.callback
		function: if index < 0 { unsafe { nil } } else { &custom_port_io_bridges[index] }
	})
}

// Probe only an existing argument/parameter location. Ordinary calls keep their
// native validation order, and omitted stdio is not materialized by this probe.
fn (m &Machine) custom_port_target(operation PortIoOperation, args []Value, vm &VM) Value {
	index := if operation in [.write_u8, .write_bytes, .read_bytes, .read_into, .read_text,
		.write_char, .write_text, .display_text, .write_datum, .write_shared, .write_simple] {
		1
	} else {
		0
	}
	default_input := operation in [.read_u8, .peek_u8, .read_bytes, .read_into, .read_char, .peek_char,
		.read_text, .read_line, .read_datum]
	target := if index < args.len {
		args[index]
	} else if (index == 1 && args.len == 1) || ((default_input || operation in [
		.newline,
		.flush_output,
	]) && index == 0 && args.len == 0) {
		m.parameter_value(vm.port_parameters[if default_input { 0 } else { 1 }].procedure_pointer())
	} else {
		return unspecified()
	}
	probe := custom_combined_facet(operation, target)
	return if isnil(custom_port_resource(probe)) { unspecified() } else { target }
}

const port_io_names = ['write-u8', 'put-u8', 'write-bytevector', 'put-bytevector', 'close-output-port',
	'close-port', 'port-position', 'set-port-position!', 'read-u8', 'peek-u8', 'get-u8', 'lookahead-u8',
	'read-bytevector', 'get-bytevector-n', 'read-bytevector!', 'get-bytevector-n!',
	'get-bytevector-some', 'get-bytevector-all', 'port-eof?', 'close-input-port', 'read-char',
	'peek-char', 'get-char', 'lookahead-char', 'read-string', 'get-string-n', 'get-string-all',
	'read-line', 'get-line', 'get-string-n!', 'write-char', 'put-char', 'write-string', 'put-string',
	'display', 'write', 'write-shared', 'write-simple', 'put-datum', 'newline', 'read', 'get-datum',
	'flush-output-port']!

fn (mut vm VM) prepare_custom_port_operation(operation PortIoOperation, target Value, args []Value) !&CustomPortOperation {
	check_custom_port_arity(operation, args.len)!
	if target.tag == .input_output_port {
		return vm.prepare_custom_combined_operation(operation, target, args)
	}
	if target.tag == .input_port {
		return vm.prepare_custom_input_operation(operation, target, args)
	}
	if custom_input_only(operation) { return failure('expected an input port') }
	if target.tag == .unspecified { return failure('expected a custom port') }
	if !target.output_pointer().binary {
		return vm.prepare_custom_text_output(operation, target, args)
	}
	closing := operation in [.close_output, .close_any]
	port := if closing { vm.output_owner(target)! } else { vm.checked_output(target)! }
	if port.busy { return failure('output port operation is already active') }
	resource := custom_output_resource(target)
	mut source := unspecified()
	mut start := 0
	mut end := 0
	mut position := unspecified()
	match operation {
		.write_u8, .put_u8 {
			byte := byte_value(args[if operation == .write_u8 { 0 } else { 1 }])!
			source = owned_bytevector([byte])
			end = 1
		}
		.write_bytes, .put_bytes {
			source = args[if operation == .write_bytes { 0 } else { 1 }]
			data := bytevector_data(source)!
			start, end = if operation == .write_bytes {
				sequence_range(args, 2, data.bytes.len)!
			} else {
				port_get_put_range(args, data.bytes.len)!
			}
		}
		.get_position {
			if !resource.get_position.is_callable() {
				return failure('output port does not support positions')
			}
		}
		.set_position {
			position = args[1]
			check_custom_binary_position(position)!
			if !resource.set_position.is_callable() {
				return failure('output port does not support setting positions')
			}
		}
		.close_output, .close_any, .flush_output {}
		else { return failure('expected a textual output port') }
	}
	if operation in [.write_u8, .put_u8, .write_bytes, .put_bytes] && start == end {
		return unsafe { nil }
	}
	return &CustomPortOperation{
		operation: operation
		target:    target
		resource:  resource
		source:    source
		end:       end
		position:  position
		offset:    start
		lease:     &CustomPortLease{ port: target, resource: resource, closing: closing }
	}
}

fn check_custom_binary_position(value Value) ! {
	if !is_exact_integer(value) || exact_sign(value) < 0 {
		return failure('custom binary port position must be a nonnegative exact integer')
	}
}

const custom_port_io_code = [
	// PortIoOperation 0
	Instruction{ op: .port_io_enter, a: 0, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 1
	Instruction{ op: .port_io_enter, a: 1, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 2
	Instruction{ op: .port_io_enter, a: 2, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 3
	Instruction{ op: .port_io_enter, a: 3, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 4
	Instruction{ op: .port_io_enter, a: 4, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 5
	Instruction{ op: .port_io_enter, a: 5, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 6
	Instruction{ op: .port_io_enter, a: 6, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 7
	Instruction{ op: .port_io_enter, a: 7, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 8
	Instruction{ op: .port_io_enter, a: 8, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 9
	Instruction{ op: .port_io_enter, a: 9, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 10
	Instruction{ op: .port_io_enter, a: 10, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 11
	Instruction{ op: .port_io_enter, a: 11, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 12
	Instruction{ op: .port_io_enter, a: 12, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 13
	Instruction{ op: .port_io_enter, a: 13, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 14
	Instruction{ op: .port_io_enter, a: 14, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 15
	Instruction{ op: .port_io_enter, a: 15, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 16
	Instruction{ op: .port_io_enter, a: 16, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 17
	Instruction{ op: .port_io_enter, a: 17, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 18
	Instruction{ op: .port_io_enter, a: 18, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 19
	Instruction{ op: .port_io_enter, a: 19, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 20
	Instruction{ op: .port_io_enter, a: 20, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 21
	Instruction{ op: .port_io_enter, a: 21, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 22
	Instruction{ op: .port_io_enter, a: 22, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 23
	Instruction{ op: .port_io_enter, a: 23, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 24
	Instruction{ op: .port_io_enter, a: 24, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 25
	Instruction{ op: .port_io_enter, a: 25, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 26
	Instruction{ op: .port_io_enter, a: 26, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 27
	Instruction{ op: .port_io_enter, a: 27, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 28
	Instruction{ op: .port_io_enter, a: 28, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 29
	Instruction{ op: .port_io_enter, a: 29, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 30
	Instruction{ op: .port_io_enter, a: 30, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 31
	Instruction{ op: .port_io_enter, a: 31, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 32
	Instruction{ op: .port_io_enter, a: 32, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 33
	Instruction{ op: .port_io_enter, a: 33, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 34
	Instruction{ op: .port_io_enter, a: 34, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 35
	Instruction{ op: .port_io_enter, a: 35, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 36
	Instruction{ op: .port_io_enter, a: 36, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 37
	Instruction{ op: .port_io_enter, a: 37, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 38
	Instruction{ op: .port_io_enter, a: 38, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 39
	Instruction{ op: .port_io_enter, a: 39, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 40
	Instruction{ op: .port_io_enter, a: 40, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 41
	Instruction{ op: .port_io_enter, a: 41, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
	// PortIoOperation 42
	Instruction{ op: .port_io_enter, a: 42, origin: reader.no_node }
	Instruction{ op: .port_io_step, origin: reader.no_node }
	Instruction{ op: .port_io_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
]!

const custom_port_io_bridges = [
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[0], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[4], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[8], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[12], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[16], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[20], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[24], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[28], 4) }
	},
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[32], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[36], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[40], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[44], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[48], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[52], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[56], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[60], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[64], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[68], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[72], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[76], 4) }
	},
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[80], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[84], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[88], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[92], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[96], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[100], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[104], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[108], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[112], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[116], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[120], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[124], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[128], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[132], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[136], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[140], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[144], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[148], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[152], 4) }
	}
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[156], 4) }
	},
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[160], 4) }
	},
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[164], 4) }
	},
	Function{
		code:         unsafe { nil }
		params:       1
		slot_count:   1
		instructions: unsafe { static_bridge_instructions(&custom_port_io_code[168], 4) }
	},
]!

fn check_custom_port_arity(operation PortIoOperation, count int) ! {
	minimum, maximum := match operation {
		.write_u8, .write_char, .display_text, .write_datum, .write_shared, .write_simple,
		.read_text {
			1, 2
		}
		.write_bytes, .read_into, .write_text { 1, 4 }
		.put_u8, .get_bytes, .set_position, .get_text, .put_char, .put_datum { 2, 2 }
		.put_bytes, .put_text { 2, 4 }
		.read_u8, .peek_u8, .read_char, .peek_char, .read_line, .newline, .read_datum,
		.flush_output {
			0, 1
		}
		.read_bytes { 1, 2 }
		.get_into, .text_into { 4, 4 }
		else { 1, 1 }
	}
	check_arity(port_io_names[int(operation)], count, minimum, maximum)!
}
