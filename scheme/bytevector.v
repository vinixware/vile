module scheme

import encoding.utf8

@[heap]
struct Bytevector {
mut:
	bytes []u8
}

// bytevector snapshots the host array. Scheme mutations never resize its
// private storage; bytevector_items returns a separate host-owned array.
pub fn bytevector(bytes []u8) Value {
	return owned_bytevector(copy_byte_range(bytes, 0, bytes.len))
}

pub fn (value Value) bytevector_items() ![]u8 {
	bytes := bytevector_data(value)!.bytes
	return copy_byte_range(bytes, 0, bytes.len)
}

fn owned_bytevector(bytes []u8) Value {
	mut data := &Bytevector{ bytes: bytes }
	unsafe { data.bytes.flags.set(.noslices) }
	return payload_value(.bytevector, data)
}

fn (value Value) bytevector_pointer() &Bytevector {
	return unsafe { &Bytevector(value.pointer()) }
}

fn bytevector_data(value Value) !&Bytevector {
	if value.tag != .bytevector { return failure('expected a bytevector') }
	return value.bytevector_pointer()
}

fn byte_value(value Value) !u8 {
	byte := value.as_integer()!
	if byte < 0 || byte > 255 { return failure('byte must be an exact integer in 0..255') }
	return u8(byte)
}

// Caller validated the range. Copy once into fresh, independently owned storage.
fn copy_byte_range(bytes []u8, start int, end int) []u8 {
	length := end - start
	mut out := []u8{cap: length}
	if length > 0 { unsafe { vmemcpy(out.data, &u8(bytes.data) + start, length) } }
	// Capacity-only byte storage is uninitialized. Publish its length only
	// after every result byte has been written, avoiding a redundant zero fill.
	unsafe { out.len = length }
	return out
}

const bytevector_primitive_descriptors = [
	PrimitiveDescriptor{'bytevector?', Primitive.bytevectorp}
	PrimitiveDescriptor{'make-bytevector', .make_bytevector}
	PrimitiveDescriptor{'bytevector', .bytevector}
	PrimitiveDescriptor{'bytevector-length', .bytevector_length}
	PrimitiveDescriptor{'bytevector-u8-ref', .bytevector_ref}
	PrimitiveDescriptor{'bytevector-u8-set!', .bytevector_set}
	PrimitiveDescriptor{'bytevector-copy', .bytevector_copy}
	PrimitiveDescriptor{'bytevector-copy!', .bytevector_copy_into}
	PrimitiveDescriptor{'bytevector-append', .bytevector_append}
	PrimitiveDescriptor{'utf8->string', .utf8_to_string}
	PrimitiveDescriptor{'string->utf8', .string_to_utf8},
]!

fn (mut vm VM) install_bytevector_primitives() {
	for index in 0 .. bytevector_primitive_descriptors.len {
		entry := &bytevector_primitive_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .primitive, name: entry.name, owner: vm.owner, primitive: entry.primitive }))
	}
}

@[direct_array_access]
fn bytevector_call(p Primitive, args []Value, name string) !Value {
	minimum, maximum := match p {
		.bytevector, .bytevector_append { 0, -1 }
		.make_bytevector { 1, 2 }
		.bytevector_copy, .utf8_to_string, .string_to_utf8 { 1, 3 }
		.bytevector_copy_into { 3, 5 }
		.bytevector_ref { 2, 2 }
		.bytevector_set { 3, 3 }
		else { 1, 1 }
	}
	check_arity(name, args.len, minimum, maximum)!
	match p {
		.bytevectorp { return boolean(args[0].tag == .bytevector) }
		.bytevector {
			mut bytes := []u8{cap: args.len}
			for i in 0 .. args.len {
				byte := byte_value(args[i])!
				unsafe { (&u8(bytes.data))[i] = byte }
			}
			unsafe { bytes.len = args.len }
			return owned_bytevector(bytes)
		}
		.make_bytevector {
			count := allocation_count(args[0], 1)!
			fill := if args.len == 2 { byte_value(args[1])! } else { u8(0) }
			return owned_bytevector([]u8{len: count, init: fill})
		}
		.bytevector_length { return integer(bytevector_data(args[0])!.bytes.len) }
		.bytevector_ref, .bytevector_set {
			mut data := bytevector_data(args[0])!
			index := args[1].as_integer()!
			if index < 0 || index >= data.bytes.len {
				return failure('bytevector index out of range')
			}
			if p == .bytevector_ref { return integer(data.bytes[int(index)]) }
			args[0].require_mutable(.bytevector)!
			byte := byte_value(args[2])!
			// Validated pointer indexing preserves the full host index width. Array
			// store temporaries in the current V C backend narrow to C int.
			unsafe { (&u8(data.bytes.data))[int(index)] = byte }
			return unspecified()
		}
		.bytevector_copy {
			data := bytevector_data(args[0])!
			start, end := sequence_range(args, 1, data.bytes.len)!
			return owned_bytevector(copy_byte_range(data.bytes, start, end))
		}
		.bytevector_copy_into {
			args[0].require_mutable(.bytevector)!
			mut target := args[0].bytevector_pointer()
			at := args[1].as_integer()!
			source := bytevector_data(args[2])!
			start, end := sequence_range(args, 3, source.bytes.len)!
			if at < 0 || at > target.bytes.len || end - start > target.bytes.len - at {
				return failure('bytevector copy destination out of range')
			}
			if end > start {
				// Both arrays own their storage; no mutation can resize them.
				// memmove provides the specified result even for self-overlap.
				unsafe { vmemmove(&u8(target.bytes.data) + int(at), &u8(source.bytes.data) + start, end - start) }
			}
			return unspecified()
		}
		.bytevector_append {
			mut length := 0
			for i in 0 .. args.len {
				count := bytevector_data(args[i])!.bytes.len
				if count > max_int - length {
					return failure('bytevector length exceeds supported range')
				}
				length += count
			}
			mut bytes := []u8{cap: length}
			mut offset := 0
			for i in 0 .. args.len {
				source := args[i].bytevector_pointer().bytes
				if source.len > 0 {
					unsafe { vmemcpy(&u8(bytes.data) + offset, source.data, source.len) }
				}
				offset += source.len
			}
			unsafe { bytes.len = length }
			return owned_bytevector(bytes)
		}
		.string_to_utf8 {
			text, first, last, _, _ := string_range(args, 0, 1)!
			view := text_view(text.value, first, last)
			if !utf8.validate_str(view) { return failure('string contains invalid UTF-8') }
			return owned_bytevector(view.bytes())
		}
		.utf8_to_string {
			data := bytevector_data(args[0])!
			start, end := sequence_range(args, 1, data.bytes.len)!
			if end == start { return owned_string('', 0) }
			view := unsafe { tos(&u8(data.bytes.data) + start, end - start) }
			if !utf8.validate_str(view) { return failure('bytevector contains invalid UTF-8') }
			return owned_string(view.clone(), unicode_length(view))
		}
		else { return failure('unknown bytevector primitive ${name}') }
	}
}
