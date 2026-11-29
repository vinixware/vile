module scheme

import encoding.utf8

// Optional host capabilities use underlying byte positions. A Reader's position
// includes bytes returned to Vile's read-ahead buffer; Vile subtracts unread bytes.
// Methods may reenter the VM but must not operate on the same busy port.
pub interface PortPositionGetter {
mut:
	port_position() !i64
}

pub interface PortPositionSetter {
mut:
	set_port_position(i64) !
}

// Textual positions retain the port whose coordinate they describe. Input
// positions also retain reader directives and absolute diagnostic coordinates.
struct PortPosition {
	port    Value
	offset  i64
	point   InputLocation
	no_fold bool
}

const position_port_names = 'port-has-port-position? port-position port-has-set-port-position!? set-port-position!'

const position_port_descriptors = [
	NativeDescriptor{'port-has-port-position?', position_has_getter}
	NativeDescriptor{'port-position', position_get}
	NativeDescriptor{'port-has-set-port-position!?', position_has_setter}
	NativeDescriptor{'set-port-position!', position_set},
]!

fn (mut vm VM) install_position_ports() {
	for index in 0 .. position_port_descriptors.len {
		entry := &position_port_descriptors[index]
		vm.bind_global(entry.name, vm.port_native_procedure(entry))
	}
}

fn position_has_getter(mut vm VM, args []Value) !Value {
	check_arity('port-has-port-position?', args.len, 1, 1)!
	return boolean(vm.port_has_position(args[0])!)
}

fn position_has_setter(mut vm VM, args []Value) !Value {
	check_arity('port-has-set-port-position!?', args.len, 1, 1)!
	return boolean(vm.port_has_set_position(args[0])!)
}

fn position_get(mut vm VM, args []Value) !Value {
	check_arity('port-position', args.len, 1, 1)!
	return vm.port_position(args[0])
}

fn position_set(mut vm VM, args []Value) !Value {
	check_arity('set-port-position!', args.len, 2, 2)!
	vm.set_port_position(args[0], args[1])!
	return unspecified()
}

fn (mut vm VM) position_capability(value Value, setter bool) !bool {
	vm.ready()!
	if value.tag == .input_output_port {
		vm.input_owner(value)!
		check_combined_busy(value)!
		resource := custom_port_resource(value)
		if !isnil(resource) {
			if resource.closed || !isnil(resource.input_adapter) || !isnil(resource.output_adapter) {
				return false
			}
			return (if setter { resource.set_position } else { resource.get_position }).is_callable()
		}
		file := combined_file_resource(value)
		return !isnil(file) && file.seekable && file.stream.file.is_opened
	}
	if value.tag == .input_port {
		mut port := vm.input_owner(value)!
		if port.busy { return failure('input port operation is already active') }
		if port.closed { return false }
		resource := custom_input_resource(value)
		if !isnil(resource) {
			if !isnil(resource.input_adapter) { return false }
			return (if setter { resource.set_position } else { resource.get_position }).is_callable()
		}
		if port.memory_input { return true }
		if !isnil(port.stream) {
			if !port.stream.raw { return false }
			return file_has_position(port.stream.file.fd)
		}
		return if setter {
			port.source is PortPositionSetter
		} else {
			port.source is PortPositionGetter
		}
	}
	mut port := vm.output_owner(value)!
	if port.busy { return failure('output port operation is already active') }
	if port.closed { return false }
	resource := custom_output_resource(value)
	if !isnil(resource) {
		if !isnil(resource.output_adapter) { return false }
		return (if setter { resource.set_position } else { resource.get_position }).is_callable()
	}
	if !isnil(port.memory_output) { return true }
	if !isnil(port.stream) {
		if !port.stream.raw { return false }
		return file_has_position(port.stream.file.fd)
	}
	return if setter { port.sink is PortPositionSetter } else { port.sink is PortPositionGetter }
}

pub fn (mut vm VM) port_has_position(value Value) !bool {
	return vm.position_capability(value, false)
}

pub fn (mut vm VM) port_has_set_position(value Value) !bool {
	return vm.position_capability(value, true)
}

fn (mut port InputPort) source_position() !i64 {
	if !isnil(port.stream) && port.stream.raw {
		return file_port_position(port.stream.file.fd, 0, true)
	}
	if mut port.source is PortPositionGetter {
		mut source := port.source
		return source.port_position()
	}
	return failure('input port does not support positions')
}

fn (mut port InputPort) seek_source(position i64) ! {
	if !isnil(port.stream) && port.stream.raw {
		file_port_position(port.stream.file.fd, position, false)!
		return
	}
	if mut port.source is PortPositionSetter {
		mut source := port.source
		source.set_port_position(position)!
		return
	}
	return failure('input port does not support setting positions')
}

fn (mut port OutputPort) sink_position() !i64 {
	if !isnil(port.stream) && port.stream.raw {
		position := file_port_position(port.stream.file.fd, 0, true)!
		if position > max_i64 - port.stream.pending.len {
			return failure('port position exceeds supported range')
		}
		return position + port.stream.pending.len
	}
	if mut port.sink is PortPositionGetter {
		mut sink := port.sink
		return sink.port_position()
	}
	return failure('output port does not support positions')
}

fn (mut port OutputPort) seek_sink(position i64) ! {
	if !isnil(port.stream) && port.stream.raw {
		file_port_position(port.stream.file.fd, position, false)!
		return
	}
	if mut port.sink is PortPositionSetter {
		mut sink := port.sink
		sink.set_port_position(position)!
		return
	}
	return failure('output port does not support setting positions')
}

pub fn (mut vm VM) port_position(value Value) !Value {
	vm.ready()!
	if value.tag == .input_output_port {
		vm.input_owner(value)!
		check_combined_busy(value)!
		if !isnil(custom_port_resource(value)) {
			return vm.custom_combined_position_host(.get_position, value, unspecified())
		}
		file := combined_file_resource(value)
		if isnil(file) { return failure('combined port does not support positions') }
		return integer(file.position()!)
	}
	if value.tag == .input_port {
		mut port := vm.checked_input(value)!
		if !isnil(custom_input_resource(value)) {
			return vm.custom_input_host_operation(.get_position, value, unspecified(), 0, 0, unspecified())
		}
		port.busy = true
		defer { port.busy = false }
		position := if port.memory_input {
			i64(port.position)
		} else {
			raw := port.source_position()!
			unread := port.buffer.len - port.position
			if raw < unread { return failure('source position precedes buffered input') }
			raw - unread
		}
		if position < 0 { return failure('input port returned a negative position') }
		if port.binary { return integer(position) }
		point := if port.memory_input {
			InputLocation{}
		} else {
			port.input_location(port.position)
		}
		return payload_value(.port_position, &PortPosition{ port: value, offset: position, point: point, no_fold: port.no_fold })
	}
	mut port := vm.checked_output(value)!
	if !isnil(custom_output_resource(value)) {
		return vm.custom_output_host_operation(.get_position, value, unspecified(), 0, 0, unspecified())
	}
	port.busy = true
	defer { port.busy = false }
	if !isnil(port.memory_output) {
		sink := port.memory_output
		cursor := if sink.position < 0 { sink.bytes.len } else { sink.position }
		if port.binary { return integer(cursor) }
		characters := if cursor == 0 {
			0
		} else {
			unicode_length(unsafe { tos(&u8(sink.bytes.data), cursor) })
		}
		return payload_value(.port_position, &PortPosition{ port: value, offset: characters })
	}
	position := port.sink_position()!
	if position < 0 { return failure('output port returned a negative position') }
	if port.binary { return integer(position) }
	return payload_value(.port_position, &PortPosition{ port: value, offset: position })
}

fn position_offset(port Value, position Value, binary bool) !(i64, &PortPosition) {
	if binary {
		offset := position.as_integer()!
		if offset < 0 { return failure('port position must be nonnegative') }
		return offset, unsafe { nil }
	}
	if position.tag != .port_position { return failure('expected a textual port position') }
	token := unsafe { &PortPosition(position.pointer()) }
	if token.port.tag != port.tag || token.port.pointer() != port.pointer() {
		return failure('position belongs to another port')
	}
	return token.offset, token
}

pub fn (mut vm VM) set_port_position(value Value, position Value) ! {
	vm.ready()!
	if value.tag == .input_output_port {
		vm.input_owner(value)!
		check_combined_busy(value)!
		if !isnil(custom_port_resource(value)) {
			vm.custom_combined_position_host(.set_position, value, position)!
			return
		}
		mut file := combined_file_resource(value)
		if isnil(file) { return failure('combined port does not support setting positions') }
		offset, _ := position_offset(value, position, true)!
		file.seek(offset)!
		return
	}
	if value.tag == .input_port {
		mut port := vm.checked_input(value)!
		if !isnil(custom_input_resource(value)) {
			vm.custom_input_host_operation(.set_position, value, unspecified(), 0, 0, position)!
			return
		}
		offset, token := position_offset(value, position, port.binary)!
		if port.memory_input && offset > port.buffer.len {
			return failure('input position out of bounds')
		}
		port.busy = true
		defer { port.busy = false }
		if port.memory_input {
			port.position = int(offset)
			port.location = unsafe { nil }
		} else {
			port.seek_source(offset)!
			unsafe { port.buffer.len = 0 }
			port.position = 0
			port.mark = -1
			port.ended = false
			if !port.binary {
				if isnil(port.location) { port.location = &InputLocation{} }
				unsafe { *port.location = token.point }
			}
		}
		if !port.binary { port.no_fold = token.no_fold }
		return
	}
	mut port := vm.checked_output(value)!
	if !isnil(custom_output_resource(value)) {
		vm.custom_output_host_operation(.set_position, value, unspecified(), 0, 0, position)!
		return
	}
	offset, token := position_offset(value, position, port.binary)!
	mut memory_offset := 0
	if !isnil(port.memory_output) {
		if port.binary {
			if offset > max_int - 1 { return failure('output position exceeds supported range') }
			memory_offset = int(offset)
		} else {
			memory_offset = memory_character_offset(port.memory_output.bytes, offset)!
		}
	}
	vm.flush_output_port(value)!
	port.busy = true
	defer { port.busy = false }
	if !isnil(port.memory_output) {
		port.memory_output.position = if memory_offset == port.memory_output.bytes.len {
			-1
		} else {
			memory_offset
		}
	} else {
		port.seek_sink(offset)!
	}
}

fn memory_character_offset(bytes []u8, count i64) !int {
	if count < 0 || count > bytes.len { return failure('textual position out of bounds') }
	if count == 0 { return 0 }
	text := unsafe { tos(&u8(bytes.data), bytes.len) }
	mut offset := 0
	for _ in 0 .. int(count) {
		if offset == text.len { return failure('textual position out of bounds') }
		_, width := utf8.decode_rune_at(text, offset)
		offset += width
	}
	return offset
}

// Snapshots returned by get-output-* never alias this private backing array.
// Only this less-common overwrite path scans characters or moves a suffix.
fn (mut sink MemoryPortOutput) write_positioned(bytes []u8) !int {
	if bytes.len == 0 { return 0 }
	if sink.binary {
		if bytes.len > max_int - 1 - sink.position {
			return failure('memory port exceeds supported length')
		}
		end := sink.position + bytes.len
		if end > sink.bytes.len {
			old_length := sink.bytes.len
			sink.bytes.ensure_cap(end)
			unsafe {
				sink.bytes.len = end
				if sink.position > old_length {
					vmemset(&u8(sink.bytes.data) + old_length, 0, sink.position - old_length)
				}
			}
		}
		unsafe { vmemmove(&u8(sink.bytes.data) + sink.position, bytes.data, bytes.len) }
		sink.position = if end == sink.bytes.len { -1 } else { end }
		return bytes.len
	}
	added := unsafe { tos(&u8(bytes.data), bytes.len) }
	current := if sink.bytes.len == 0 {
		''
	} else {
		unsafe { tos(&u8(sink.bytes.data), sink.bytes.len) }
	}
	mut suffix := sink.position
	for _ in 0 .. unicode_length(added) {
		if suffix == current.len { break }
		_, width := utf8.decode_rune_at(current, suffix)
		suffix += width
	}
	remaining := sink.bytes.len - suffix
	if bytes.len > max_int - 1 - sink.position - remaining {
		return failure('memory port exceeds supported length')
	}
	length := sink.position + bytes.len + remaining
	sink.bytes.ensure_cap(length)
	unsafe {
		vmemmove(&u8(sink.bytes.data) + sink.position + bytes.len, &u8(sink.bytes.data) + suffix, remaining)
		vmemmove(&u8(sink.bytes.data) + sink.position, bytes.data, bytes.len)
		sink.bytes.len = length
	}
	sink.position += bytes.len
	if sink.position == sink.bytes.len { sink.position = -1 }
	return bytes.len
}
