module scheme

import math.big

fn bytevector_width(value Value) !int {
	width := value.as_integer()!
	if width < 1 || width > arithmetic_max_bits / 8 {
		return failure('bytevector integer width exceeds supported bit range')
	}
	return int(width)
}

fn bytevector_integer_range(value Value, width int, signed bool) ! {
	if !is_exact_integer(value) { return failure('expected an exact integer') }
	sign := exact_sign(value)
	bits := width * 8
	magnitude_bits := bitwise_magnitude_bits(value)
	if !signed {
		if sign < 0 || magnitude_bits > bits {
			return failure('unsigned bytevector integer out of range')
		}
		return
	}
	if magnitude_bits < bits { return }
	if sign < 0 && magnitude_bits == bits {
		power := if value.tag == .integer {
			n := magnitude(value.whole())
			n & (n - 1) == 0
		} else {
			big_abs_view(value.big_integer_pointer().value).is_power_of_2()
		}
		if power { return }
	}
	return failure('signed bytevector integer out of range')
}

fn bytevector_low_word(value Value) u64 {
	if value.tag == .integer { return u64(value.whole()) }
	n := value.big_integer_pointer().value
	mut word := u64(0)
	for bit in 0 .. 64 { if n.get_bit(u32(bit)) { word |= u64(1) << bit } }
	return word
}

// Read a logically big-endian byte without creating or reversing an array.
@[direct_array_access; inline]
fn bytevector_ordered_byte(bytes []u8, at int, width int, index int, little bool) u8 {
	return bytes[at + if little { width - 1 - index } else { index }]
}

@[direct_array_access]
fn bytevector_integer_read(bytes []u8, at int, width int, little bool, signed bool) Value {
	negative := signed && bytevector_ordered_byte(bytes, at, width, 0, little) >= 128
	fill := if negative { u8(255) } else { u8(0) }
	mut first := 0
	// Trim sign/zero extension before choosing the immediate result path.
	for first < width - 1 && bytevector_ordered_byte(bytes, at, width, first, little) == fill {
		next := bytevector_ordered_byte(bytes, at, width, first + 1, little)
		if negative && next < 128 { break }
		first++
	}
	count := width - first
	if count <= 8 {
		mut word := u64(0)
		for i in first .. width {
			word = (word << 8) | bytevector_ordered_byte(bytes, at, width, i, little)
		}
		if negative { return integer(bytevector_signed_word(word, count)) }
		if word <= u64(max_i64) { return integer(i64(word)) }
	}
	if !little && !negative {
		// big.integer_from_bytes snapshots the synchronous source view into limbs.
		return owned_big_integer(big.integer_from_bytes(bytevector_borrow_bytes(bytes, at + first, count)))
	}
	mut storage, mut temporary := unicode_temp_bytes(count)
	defer { storage.free() }
	mut carry := if negative { 1 } else { 0 }
	for i := count - 1; i >= 0; i-- {
		byte := bytevector_ordered_byte(bytes, at, width, first + i, little)
		if negative {
			sum := int(u8(~byte)) + carry
			temporary[i] = u8(sum)
			carry = sum >> 8
		} else {
			temporary[i] = byte
		}
	}
	absolute := big.integer_from_bytes(temporary)
	return owned_big_integer(if negative { big_neg_view(absolute) } else { absolute })
}

// Prevalidated magnitude bytes stream directly into the fixed destination. A
// negative big input uses a borrowed positive header and one two's-complement
// carry; no repeated big arithmetic or per-bit negative borrow scans occur.
@[direct_array_access]
fn bytevector_integer_write(mut bytes []u8, at int, width int, little bool, value Value) {
	if value.tag == .integer {
		word := u64(value.whole())
		for i in 0 .. width {
			byte := if i < 8 {
				u8(word >> (i * 8))
			} else if value.whole() < 0 {
				u8(255)
			} else {
				u8(0)
			}
			unsafe { (&u8(bytes.data))[at + if little { i } else { width - 1 - i }] = byte }
		}
		return
	}
	n := value.big_integer_pointer().value
	absolute := big_abs_view(n)
	mut carry := if n.signum < 0 { 1 } else { 0 }
	for i in 0 .. width {
		mut byte := u8(0)
		for bit in 0 .. 8 { if absolute.get_bit(u32(i * 8 + bit)) { byte |= u8(1) << bit } }
		if n.signum < 0 {
			sum := int(u8(~byte)) + carry
			byte = u8(sum)
			carry = sum >> 8
		}
		unsafe { (&u8(bytes.data))[at + if little { i } else { width - 1 - i }] = byte }
	}
}

@[direct_array_access]
fn bytevector_generic_integer(args []Value, name string, signed bool, store bool) !Value {
	count := if store { 5 } else { 4 }
	check_arity(name, args.len, count, count)!
	width := bytevector_width(args[args.len - 1])!
	little := bytevector_little(args[args.len - 2])!
	at := bytevector_window(args[0], args[1], width, false)!
	if !store {
		return bytevector_integer_read(args[0].bytevector_pointer().bytes, at, width, little, signed)
	}
	args[0].require_mutable(.bytevector)!
	bytevector_integer_range(args[2], width, signed)!
	mut data := args[0].bytevector_pointer()
	bytevector_integer_write(mut data.bytes, at, width, little, args[2])
	return unspecified()
}

@[direct_array_access]
fn bytevector_integer_list(args []Value, name string, signed bool, octets bool, to_bytes bool) !Value {
	count := if octets { 1 } else { 3 }
	check_arity(name, args.len, count, count)!
	width := if octets { 1 } else { bytevector_width(args[2])! }
	little := if octets { false } else { bytevector_little(args[1])! }
	if !to_bytes {
		data := bytevector_data(args[0])!
		if data.bytes.len % width != 0 {
			return failure('bytevector length must be divisible by integer width')
		}
		mut result := nil_value()
		for at := data.bytes.len - width; at >= 0; at -= width {
			result = cons(bytevector_integer_read(data.bytes, at, width, little, signed), result)
		}
		return result
	}
	length := args[0].list_length()!
	if length > max_int / width { return failure('bytevector length exceeds supported range') }
	mut cursor := args[0]
	for _ in 0 .. length {
		bytevector_integer_range(cursor.pair_pointer().car, width, signed)!
		cursor = cursor.pair_pointer().cdr
	}
	mut bytes := []u8{cap: length * width}
	unsafe { bytes.len = length * width }
	cursor = args[0]
	for i in 0 .. length {
		bytevector_integer_write(mut bytes, i * width, width, little, cursor.pair_pointer().car)
		cursor = cursor.pair_pointer().cdr
	}
	return owned_bytevector(bytes)
}
