module scheme

import strings
import encoding.utf8

const sequence_primitive_descriptors = [
	PrimitiveDescriptor{'make-list', Primitive.make_list}
	PrimitiveDescriptor{'list-copy', .list_copy}
	PrimitiveDescriptor{'list-set!', .list_set}
	PrimitiveDescriptor{'vector-copy', .vector_copy}
	PrimitiveDescriptor{'vector-copy!', .vector_copy_into}
	PrimitiveDescriptor{'vector-append', .vector_append}
	PrimitiveDescriptor{'string-copy!', .string_copy_into}
	PrimitiveDescriptor{'vector->string', .vector_to_string}
	PrimitiveDescriptor{'string->vector', .string_to_vector}
	PrimitiveDescriptor{'boolean=?', .boolean_eq}
	PrimitiveDescriptor{'symbol=?', .symbol_eq},
]!

fn (mut vm VM) install_sequence_primitives() {
	for index in 0 .. sequence_primitive_descriptors.len {
		entry := &sequence_primitive_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .primitive, name: entry.name, owner: vm.owner, primitive: entry.primitive }))
	}
}

@[direct_array_access]
fn sequence_range(args []Value, offset int, length int) !(int, int) {
	start := if args.len > offset { args[offset].as_integer()! } else { i64(0) }
	end := if args.len > offset + 1 { args[offset + 1].as_integer()! } else { i64(length) }
	if start < 0 || end < start || end > length { return failure('sequence range out of bounds') }
	return int(start), int(end)
}

fn vector_data(value Value) !&Vector {
	if value.tag != .vector { return failure('expected a vector') }
	return value.vector_pointer()
}

// Return character indexes and their byte offsets without making a substring.
@[direct_array_access]
fn string_range(args []Value, index int, offset int) !(&StringData, int, int, int, int) {
	_ := string_data(args[index])!
	text := args[index].string_pointer()
	start, end := sequence_range(args, offset, text.length)!
	first := if start == text.length { text.value.len } else { text_offset(text, start)! }
	mut last := first
	if end == text.length {
		last = text.value.len
	} else if text.length == text.value.len {
		last = end
	} else {
		for _ in start .. end {
			_, width := utf8.decode_rune_at(text.value, last)
			last += width
		}
	}
	return text, first, last, start, end
}

fn copy_string_range(args []Value) !Value {
	text, first, last, start, end := string_range(args, 0, 1)!
	return owned_string(text_view(text.value, first, last).clone(), end - start)
}

// Callers supply validated Unicode scalars. Reserve the exact UTF-8 length and
// transfer Buffer's allocation, avoiding Builder growth and its final copy.
fn encode_characters(chars []rune) !Value {
	if chars.len > (max_int - 1) / 4 { return failure('string length exceeds supported range') }
	mut bytes := 0
	for ch in chars {
		bytes += if ch < 0x80 {
			1
		} else if ch < 0x800 {
			2
		} else if ch < 0x10000 {
			3
		} else {
			4
		}
	}
	mut out := strings.new_buffer(bytes)
	mut buffer := [5]u8{}
	for ch in chars {
		// The fragment borrows this stack buffer only until write_string has
		// copied it. Its explicit length preserves embedded NUL characters.
		fragment := unsafe { utf32_to_str_no_malloc(u32(ch), mut &buffer[0]) }
		out.write_string(fragment)
	}
	return owned_string(out.take_string(), chars.len)
}

fn fill_string_range(args []Value) !Value {
	args[0].require_mutable(.string)!
	ch := args[1].as_character()!
	mut text, first, last, start, end := string_range(args, 0, 2)!
	count := end - start
	if count == 0 { return unspecified() }
	encoded := ch.str()
	if count > max_int / encoded.len { return failure('string length exceeds supported range') }
	width := count * encoded.len
	if width == last - first {
		// Equal byte length is safe to fill in place, even when old individual
		// character widths differ; the complete replacement is valid UTF-8.
		unsafe {
			mut target := &u8(text.value.str) + first
			for i in 0 .. count {
				for j, byte in encoded { target[i * encoded.len + j] = byte }
			}
		}
		text.revision++
		return unspecified()
	}
	if start == 0 && end == text.length {
		text.value = encoded.repeat(count)
		text.revision++
		return unspecified()
	}
	retained := text.value.len - (last - first)
	if width > max_int - retained { return failure('string length exceeds supported range') }
	old := text.value
	mut out := strings.new_buffer(retained + width)
	out.write_string(text_view(old, 0, first))
	for _ in 0 .. count { out.write_string(encoded) }
	out.write_string(text_view(old, last, old.len))
	text.value = out.take_string()
	text.revision++
	return unspecified()
}

fn copy_string_into(args []Value) !Value {
	args[0].require_mutable(.string)!
	mut target := args[0].string_pointer()
	source, first, last, start, end := string_range(args, 2, 3)!
	at := args[1].as_integer()!
	count := end - start
	if at < 0 || at > target.length || count > target.length - at {
		return failure('string copy destination out of bounds')
	}
	if count == 0 { return unspecified() }
	to_first := text_offset(target, at)!
	to_last := text_offset(target, at + count)!
	bytes := last - first
	if bytes == to_last - to_first {
		// Both buffers remain rooted and no allocation intervenes. memmove
		// handles self-copy and overlapping byte ranges in either direction.
		unsafe { vmemmove(target.value.str + to_first, source.value.str + first, bytes) }
		target.revision++
		return unspecified()
	}
	old := target.value
	retained := old.len - (to_last - to_first)
	if bytes > max_int - retained { return failure('string length exceeds supported range') }
	mut out := strings.new_buffer(retained + bytes)
	out.write_string(text_view(old, 0, to_first))
	out.write_string(text_view(source.value, first, last))
	out.write_string(text_view(old, to_last, old.len))
	target.value = out.take_string()
	target.revision++
	return unspecified()
}

fn copy_list(source Value) !Value {
	mut out := ListBuilder{}
	mut current := source
	mut slow := source
	mut count := 0
	for current.tag == .pair {
		pair := current.pair_pointer()
		out.push(pair.car)
		current = pair.cdr
		count++
		if count % 2 == 0 {
			slow = slow.pair_pointer().cdr
			if current.tag == .pair && current.pointer() == slow.pointer() {
				return failure('list-copy needs a non-circular list')
			}
		}
	}
	return out.finish(current)
}

@[direct_array_access]
fn sequence_call(p Primitive, args []Value, name string) !Value {
	minimum, maximum := match p {
		.make_list { 1, 2 }
		.list_copy { 1, 1 }
		.list_set { 3, 3 }
		.vector_copy, .vector_to_string, .string_to_vector { 1, 3 }
		.vector_copy_into, .string_copy_into { 3, 5 }
		.vector_append { 0, -1 }
		.boolean_eq, .symbol_eq { 2, -1 }
		else { return failure('invalid sequence primitive') }
	}
	check_arity(name, args.len, minimum, maximum)!
	match p {
		.make_list {
			count := allocation_count(args[0], int(sizeof(Pair)))!
			fill := if args.len == 2 { args[1] } else { unspecified() }
			mut out := ListBuilder{}
			for _ in 0 .. count { out.push(fill) }
			return out.finish(nil_value())
		}
		.list_copy { return copy_list(args[0]) }
		.list_set {
			index := args[1].as_integer()!
			if index < 0 { return failure('list index must be nonnegative') }
			mut cursor := args[0]
			for _ in i64(0) .. index {
				if cursor.tag != .pair { return failure('list index out of bounds') }
				cursor = cursor.pair_pointer().cdr
			}
			cursor.require_mutable(.pair)!
			mut target := cursor.pair_pointer()
			target.car = args[2]
			return unspecified()
		}
		.boolean_eq {
			first := args[0].as_boolean()!
			mut matches := true
			for i in 1 .. args.len { if args[i].as_boolean()! != first { matches = false } }
			return boolean(matches)
		}
		.symbol_eq {
			first := args[0].symbol_name()!
			mut matches := true
			for i in 1 .. args.len { if args[i].symbol_name()! != first { matches = false } }
			return boolean(matches)
		}
		.vector_copy {
			source := vector_data(args[0])!
			start, end := sequence_range(args, 1, source.items.len)!
			items := copy_values(source.items, start, end)
			return payload_value(.vector, &Vector{ items: items })
		}
		.vector_copy_into {
			args[0].require_mutable(.vector)!
			mut target := args[0].vector_pointer()
			source := vector_data(args[2])!
			start, end := sequence_range(args, 3, source.items.len)!
			at := args[1].as_integer()!
			count := end - start
			if at < 0 || at > target.items.len || count > target.items.len - at {
				return failure('vector copy destination out of bounds')
			}
			if count > 0 {
				// Both spans were validated before mutation; memmove also handles
				// distinct Vector headers borrowing overlapping host storage.
				unsafe { vmemmove(&Value(target.items.data) + int(at), &Value(source.items.data) + start, count * int(sizeof(Value))) }
			}
			return unspecified()
		}
		.vector_append {
			mut count := 0
			for value in args {
				length := vector_data(value)!.items.len
				if length > max_int / int(sizeof(Value)) - count {
					return failure('vector length exceeds supported range')
				}
				count += length
			}
			mut items := value_storage(count)
			mut index := 0
			for value in args {
				for item in value.vector_pointer().items {
					container_store_validated(mut items, index, item)
					index++
				}
			}
			return payload_value(.vector, &Vector{ items: items })
		}
		.vector_to_string {
			source := vector_data(args[0])!
			start, end := sequence_range(args, 1, source.items.len)!
			mut chars := []rune{len: end - start}
			for i in 0 .. chars.len {
				container_store_validated(mut chars, i, source.items[start + i].as_character()!)
			}
			return encode_characters(chars)
		}
		.string_to_vector {
			text, first, last, start, end := string_range(args, 0, 1)!
			mut items := value_storage(end - start)
			mut index := 0
			for ch in text_view(text.value, first, last).runes_iterator() {
				container_store_validated(mut items, index, character(ch)!)
				index++
			}
			return payload_value(.vector, &Vector{ items: items })
		}
		.string_copy_into { return copy_string_into(args) }
		else { return failure('invalid sequence primitive') }
	}
}
