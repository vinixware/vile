module scheme

import encoding.utf8

// Only successful, non-allocating reads enter here. Unspecified is a decline
// sentinel; a pair containing it simply takes the complete dispatcher instead.
@[direct_array_access]
fn read_primitive(p Primitive, x Value, y Value, argc int) Value {
	if argc == 1 {
		match p {
			.not { return boolean(!x.is_true()) }
			.car { if x.tag == .pair { return x.pair_pointer().car } }
			.cdr { if x.tag == .pair { return x.pair_pointer().cdr } }
			.nullp { return boolean(x.tag == .nil) }
			.pairp { return boolean(x.tag == .pair) }
			.booleanp { return boolean(x.tag == .boolean) }
			.stringp { return boolean(x.tag == .string) }
			.symbolp { return boolean(x.tag == .symbol) }
			.characterp { return boolean(x.tag == .character) }
			.vectorp { return boolean(x.tag == .vector) }
			.bytevectorp { return boolean(x.tag == .bytevector) }
			.vector_length { if x.tag == .vector { return integer(x.vector_pointer().items.len) } }
			.string_length { if x.tag == .string { return integer(x.string_pointer().length) } }
			.bytevector_length { if x.tag == .bytevector { return integer(x.bytevector_pointer().bytes.len) } }
			.char_to_integer { if x.tag == .character { return integer(x.whole()) } }
			else {}
		}
	} else if argc == 2 && y.tag == .integer {
		index := y.whole()
		if p == .string_ref && x.tag == .string {
			text := x.string_pointer()
			if index < 0 || index >= text.length { return unspecified() }
			offset := text_offset(text, index) or { return unspecified() }
			ch, _ := utf8.decode_rune_at(text.value, offset)
			return character(ch) or { return unspecified() }
		} else if p == .bytevector_ref && x.tag == .bytevector {
			bytes := x.bytevector_pointer().bytes
			if index < 0 || index >= bytes.len { return unspecified() }
			return integer(unsafe { (&u8(bytes.data))[index] })
		}
	}
	return unspecified()
}

