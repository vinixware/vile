module scheme

import encoding.utf8
import math

// The R6 names use port-first arguments and start/count ranges. They share the
// existing text/binary port implementation; none builds a second argument array.
const get_put_port_names = 'get-u8 lookahead-u8 get-bytevector-n get-bytevector-n! get-bytevector-some get-bytevector-all put-u8 put-bytevector get-char lookahead-char get-string-n get-string-n! get-string-all get-line get-datum put-char put-string put-datum'

const get_put_port_descriptors = [
	NativeDescriptor{'get-u8', port_get_u8}
	NativeDescriptor{'lookahead-u8', port_lookahead_u8}
	NativeDescriptor{'get-bytevector-n', port_get_bytevector_n}
	NativeDescriptor{'get-bytevector-n!', port_get_bytevector_into}
	NativeDescriptor{'get-bytevector-some', port_get_bytevector_some}
	NativeDescriptor{'get-bytevector-all', port_get_bytevector_all}
	NativeDescriptor{'put-u8', port_put_u8}
	NativeDescriptor{'put-bytevector', port_put_bytevector}
	NativeDescriptor{'get-char', port_get_char}
	NativeDescriptor{'lookahead-char', port_lookahead_char}
	NativeDescriptor{'get-string-n', port_get_string_n}
	NativeDescriptor{'get-string-n!', port_get_string_into}
	NativeDescriptor{'get-string-all', port_get_string_all}
	NativeDescriptor{'get-line', port_get_line}
	NativeDescriptor{'get-datum', port_get_datum}
	NativeDescriptor{'put-char', port_put_char}
	NativeDescriptor{'put-string', port_put_string}
	NativeDescriptor{'put-datum', port_put_datum},
]!

fn (mut vm VM) install_get_put_ports() {
	for index in 0 .. get_put_port_descriptors.len {
		entry := &get_put_port_descriptors[index]
		vm.bind_global(entry.name, vm.port_native_procedure(entry))
	}
}

fn port_get_put_range(args []Value, length int) !(int, int) {
	start := if args.len > 2 { args[2].as_integer()! } else { i64(0) }
	if start < 0 || start > length { return failure('port range start out of bounds') }
	count := if args.len > 3 { args[3].as_integer()! } else { i64(length) - start }
	// Subtraction also validates start+count without overflowing a signed int.
	if count < 0 || count > i64(length) - start { return failure('port range count out of bounds') }
	return int(start), int(start + count)
}

fn port_get_u8(mut vm VM, args []Value) !Value {
	check_arity('get-u8', args.len, 1, 1)!
	return vm.read_u8(args[0])
}

fn port_lookahead_u8(mut vm VM, args []Value) !Value {
	check_arity('lookahead-u8', args.len, 1, 1)!
	return vm.peek_u8(args[0])
}

fn port_get_bytevector_n(mut vm VM, args []Value) !Value {
	check_arity('get-bytevector-n', args.len, 2, 2)!
	count := args[1].as_integer()!
	if count < 0 || count > max_int { return failure('bytevector read count out of bounds') }
	return vm.read_bytevector(args[0], int(count))
}

fn port_get_bytevector_into(mut vm VM, args []Value) !Value {
	check_arity('get-bytevector-n!', args.len, 4, 4)!
	data := bytevector_data(args[1])!
	start, end := port_get_put_range(args, data.bytes.len)!
	return vm.read_bytevector_into(args[0], args[1], start, end)
}

pub fn (mut vm VM) read_bytevector_some(value Value) !Value {
	vm.ready()!
	mut port := vm.checked_binary_input(value)!
	if !isnil(custom_input_resource(value)) {
		return vm.custom_input_host_operation(.read_some, value, unspecified(), 0, max_int, unspecified())
	}
	port.busy = true
	defer {
		port.busy = false
		port.release_large_frame()
	}
	if !port.ensure_bytes(1)! { return eof_value() }
	// Drain the available chunk. Asking for read_size bytes through read-n would
	// wait for another callback even when some bytes have already arrived.
	bytes := copy_byte_range(port.buffer, port.position, port.buffer.len)
	port.position = port.buffer.len
	return owned_bytevector(bytes)
}

fn port_get_bytevector_some(mut vm VM, args []Value) !Value {
	check_arity('get-bytevector-some', args.len, 1, 1)!
	return vm.read_bytevector_some(args[0])
}

fn port_get_bytevector_all(mut vm VM, args []Value) !Value {
	check_arity('get-bytevector-all', args.len, 1, 1)!
	return vm.read_bytevector(args[0], max_int)
}

fn port_put_u8(mut vm VM, args []Value) !Value {
	check_arity('put-u8', args.len, 2, 2)!
	byte := args[1].as_integer()!
	if byte < 0 || byte > 255 { return failure('byte must be between 0 and 255') }
	vm.write_u8(args[0], u8(byte))!
	return unspecified()
}

fn port_put_bytevector(mut vm VM, args []Value) !Value {
	check_arity('put-bytevector', args.len, 2, 4)!
	data := bytevector_data(args[1])!
	start, end := port_get_put_range(args, data.bytes.len)!
	vm.write_bytevector(args[0], args[1], start, end)!
	return unspecified()
}

fn port_get_char(mut vm VM, args []Value) !Value {
	check_arity('get-char', args.len, 1, 1)!
	return vm.read_char(args[0])
}

fn port_lookahead_char(mut vm VM, args []Value) !Value {
	check_arity('lookahead-char', args.len, 1, 1)!
	return vm.peek_char(args[0])
}

fn port_get_string_n(mut vm VM, args []Value) !Value {
	check_arity('get-string-n', args.len, 2, 2)!
	count := args[1].as_integer()!
	if count < 0 || count > max_int { return failure('string read count out of bounds') }
	return vm.read_string(args[0], int(count))
}

// Build the replacement straight from decoded input spans, keeping the target's
// unchanged prefix and suffix. No temporary Scheme string or rune array is made.
// The old header remains rooted across callbacks; publish the new string once.
pub fn (mut vm VM) read_string_into(value Value, target Value, start int, count int) !Value {
	vm.ready()!
	target.require_mutable(.string)!
	mut data := target.string_pointer()
	if start < 0 || start > data.length || count < 0 || count > data.length - start {
		return failure('string read range out of bounds')
	}
	mut port := vm.checked_text_input(value)!
	if !isnil(custom_input_resource(value)) {
		return vm.custom_text_input_host_operation(.text_into, value, target, start, count, unspecified())
	}
	if count == 0 { return integer(0) }
	first := text_offset(data, start)!
	snapshot := data.value
	revision := data.revision
	port.busy = true
	defer {
		port.busy = false
		port.release_large_frame()
	}
	_, first_width := port.peek_character()!
	if first_width == 0 { return eof_value() }
	// Own the final string allocation throughout the read. An input port may
	// return wider characters than the ones this range originally contained.
	mut capacity := snapshot.len
	mut out := unsafe { malloc_noscan(capacity + 1) }
	mut published := false
	defer {
		if !published { unsafe { free(out) } }
	}
	unsafe { vmemcpy(out, snapshot.str, first) }
	mut written := first
	mut copied := 0
	for copied < count {
		_, width := port.peek_character()!
		if width == 0 { break }
		if width > max_int - 1 - written {
			return failure('string length exceeds supported range')
		}
		if written + width > capacity {
			next := if capacity <= (max_int - 1) / 2 {
				math.max(capacity * 2, written + width)
			} else {
				written + width
			}
			out = unsafe { realloc_data(out, capacity + 1, next + 1) }
			capacity = next
		}
		unsafe { vmemcpy(out + written, &u8(port.buffer.data) + port.position, width) }
		written += width
		port.position += width
		copied++
	}
	mut suffix := first
	for _ in 0 .. copied {
		_, width := utf8.decode_rune_at(snapshot, suffix)
		suffix += width
	}
	if snapshot.len - suffix > max_int - 1 - written {
		return failure('string length exceeds supported range')
	}
	if data.revision != revision { return failure('string target changed during input') }
	length := written + (snapshot.len - suffix)
	if length > capacity { out = unsafe { realloc_data(out, capacity + 1, length + 1) } }
	unsafe {
		vmemcpy(out + written, snapshot.str + suffix, snapshot.len - suffix)
		out[length] = 0
		data.value = out.vstring_with_len(length)
	}
	published = true
	data.revision++
	return integer(copied)
}

fn port_get_string_into(mut vm VM, args []Value) !Value {
	check_arity('get-string-n!', args.len, 4, 4)!
	_ := string_data(args[1])!
	data := args[1].string_pointer()
	start, end := port_get_put_range(args, data.length)!
	return vm.read_string_into(args[0], args[1], start, end - start)
}

fn port_get_string_all(mut vm VM, args []Value) !Value {
	check_arity('get-string-all', args.len, 1, 1)!
	return vm.read_string(args[0], max_int)
}

fn port_get_line(mut vm VM, args []Value) !Value {
	check_arity('get-line', args.len, 1, 1)!
	return vm.read_port_text(args[0], -2)
}

fn port_get_datum(mut vm VM, args []Value) !Value {
	check_arity('get-datum', args.len, 1, 1)!
	return vm.read_input(args[0])
}

fn port_put_char(mut vm VM, args []Value) !Value {
	check_arity('put-char', args.len, 2, 2)!
	ch := args[1].as_character()!
	mut port := vm.checked_text_output(args[0])!
	port.write_character(u32(ch))!
	return unspecified()
}

fn port_put_string(mut vm VM, args []Value) !Value {
	check_arity('put-string', args.len, 2, 4)!
	_ := string_data(args[1])!
	data := args[1].string_pointer()
	start, end := port_get_put_range(args, data.length)!
	first := text_offset(data, start)!
	last := text_offset(data, end)!
	// Keep a stable string header alive across short writes and host callbacks.
	text := text_view(data.value, first, last)
	mut port := vm.checked_text_output(args[0])!
	port.write_text(text)!
	return unspecified()
}

fn port_put_datum(mut vm VM, args []Value) !Value {
	check_arity('put-datum', args.len, 2, 2)!
	mut port := vm.checked_text_output(args[0])!
	port.write_text(write(args[1])!)!
	return unspecified()
}
