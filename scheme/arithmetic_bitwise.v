module scheme

import math.big
import math.bits

// A portable signed31-bit storage ceiling includes every constructed temporary.
// Reserve one bit for mask/complement intermediates before boxing results.
const arithmetic_max_bits = 2147483646

fn bitwise_supported(value Value) ! {
	if bitwise_magnitude_bits(value) > arithmetic_max_bits {
		return failure('bitwise operand exceeds supported bit range')
	}
}

fn bitwise_growth(width int, count int) ! {
	if width < 0 || count < 0 || width > arithmetic_max_bits || count > arithmetic_max_bits - width {
		return failure('bitwise result exceeds supported bit range')
	}
}

fn bitwise_owned(value big.Integer) !Value {
	if value.bit_len() > arithmetic_max_bits {
		return failure('bitwise result exceeds supported bit range')
	}
	return owned_big_integer(value)
}

fn bitwise_index(value Value) ! {
	if !is_exact_integer(value) || exact_sign(value) < 0 {
		return failure('bitwise index must be a nonnegative exact integer')
	}
}

fn bitwise_bounded_index(value Value) !int {
	bitwise_index(value)!
	if value.tag != .integer || value.whole() > arithmetic_max_bits {
		return failure('bitwise result exceeds supported bit range')
	}
	return int(value.whole())
}

fn bitwise_magnitude_bits(value Value) int {
	return if value.tag == .integer {
		bits.len_64(magnitude(value.whole()))
	} else {
		value.big_integer_pointer().value.bit_len()
	}
}

fn bitwise_complement(value Value) !Value {
	if value.tag == .integer { return integer(~value.whole()) }
	bitwise_supported(value)!
	return bitwise_owned(big_neg_view(value.big_integer_pointer().value + big.one_int))
}

// The stdlib bitwise operations are magnitude-only. Complemented nonnegative
// operands reduce all infinite two's-complement sign combinations to those APIs.
fn bitwise_binary(op BitwiseOperation, a Value, b Value) !Value {
	if a.tag == .integer && b.tag == .integer {
		return integer(match op {
			.band { a.whole() & b.whole() }
			.bor { a.whole() | b.whole() }
			else { a.whole() ^ b.whole() }
		})
	}
	if a.tag == .integer {
		n := a.whole()
		if op == .band && n == 0 { return a }
		if op == .bor && n == -1 { return a }
		if (op == .band && n == -1) || (op in [.bor, .bxor] && n == 0) { return b }
		if op == .bxor && n == -1 { return bitwise_complement(b) }
	} else if b.tag == .integer {
		return bitwise_binary(op, b, a)
	}
	bitwise_supported(a)!
	bitwise_supported(b)!
	x, y := big_integer_data(a)!, big_integer_data(b)!
	xn, yn := x.signum < 0, y.signum < 0
	left := if xn { big_abs_view(x) - big.one_int } else { x }
	right := if yn { big_abs_view(y) - big.one_int } else { y }
	mut result := big.zero_int
	mut complement := false
	if op == .bxor {
		result = left.bitwise_xor(right)
		complement = xn != yn
	} else if op == .band {
		if xn && yn {
			result = left.bitwise_or(right)
			complement = true
		} else if xn {
			result = right - left.bitwise_and(right)
		} else if yn {
			result = left - left.bitwise_and(right)
		} else {
			result = left.bitwise_and(right)
		}
	} else {
		if xn && yn {
			result = left.bitwise_and(right)
			complement = true
		} else if xn {
			result = left - left.bitwise_and(right)
			complement = true
		} else if yn {
			result = right - left.bitwise_and(right)
			complement = true
		} else {
			result = left.bitwise_or(right)
		}
	}
	return bitwise_owned(if complement { big_neg_view(result + big.one_int) } else { result })
}

fn bitwise_select(mask Value, yes Value, no Value) !Value {
	return bitwise_binary(.bor, bitwise_binary(.band, mask, yes)!, bitwise_binary(.band, bitwise_complement(mask)!, no)!)
}

fn bitwise_bit(value Value, index Value) !bool {
	bitwise_index(index)!
	width := bitwise_magnitude_bits(value)
	if index.tag == .big_integer || index.whole() >= width { return exact_sign(value) < 0 }
	position := int(index.whole())
	if value.tag == .integer { return u64(value.whole()) & (u64(1) << position) != 0 }
	return value.big_integer_pointer().value.get_bit(u32(position))
}

fn bitwise_shift(value Value, index Value, left bool) !Value {
	bitwise_index(index)!
	if exact_sign(value) == 0 { return value }
	width := bitwise_magnitude_bits(value)
	if !left && (index.tag == .big_integer || index.whole() >= width) {
		return integer(if exact_sign(value) < 0 { -1 } else { 0 })
	}
	count := bitwise_bounded_index(index)!
	if count == 0 { return value }
	if value.tag == .integer {
		if !left { return integer(fixnum_right(value.whole(), count)) }
		if count < 64 {
			if shifted := fixnum_left(value.whole(), count) { return integer(shifted) }
		}
	}
	bitwise_supported(value)!
	if left { bitwise_growth(width, count)! }
	x := big_integer_data(value)!
	if left { return bitwise_owned(x.left_shift(u32(count))) }
	if x.signum >= 0 { return bitwise_owned(x.right_shift(u32(count))) }
	positive := (big_abs_view(x) - big.one_int).right_shift(u32(count))
	return bitwise_owned(big_neg_view(positive + big.one_int))
}

fn bitwise_mask(width int) !Value {
	bitwise_growth(0, width)!
	if width < 63 { return integer(i64((u64(1) << width) - 1)) }
	return bitwise_owned(big.one_int.left_shift(u32(width)) - big.one_int)
}

fn bitwise_field(value Value, start int, end int) !Value {
	if start == end { return integer(0) }
	return bitwise_binary(.band, bitwise_shift(value, integer(start), false)!, bitwise_mask(end - start)!)
}

fn bitwise_copy_field(value Value, start int, end int, source Value) !Value {
	if start == end { return value }
	mask := bitwise_mask(end - start)!
	from := bitwise_binary(.band, source, mask)!
	return bitwise_select(bitwise_shift(mask, integer(start), true)!, bitwise_shift(from, integer(start), true)!, value)
}

// Magnitude access avoids the negative get_bit lower-digit borrow scan for each
// bit. These public APIs perform no copies or temporary large-number arithmetic.
fn bitwise_stat(op BitwiseOperation, value Value) !Value {
	if value.tag == .integer {
		n := value.whole()
		return integer(match op {
			.bit_count {
				if n < 0 {
					-1 - i64(bits.ones_count_64(u64(~n)))
				} else {
					i64(bits.ones_count_64(u64(n)))
				}
			}
			.length { bits.len_64(u64(if n < 0 { ~n } else { n })) }
			else {
				if n == 0 { -1 } else { bits.trailing_zeros_64(u64(n)) }
			}
		})
	}
	x := value.big_integer_pointer().value
	absolute := big_abs_view(x)
	length := absolute.bit_len()
	if op == .length { return integer(length - int(x.signum < 0 && absolute.is_power_of_2())) }
	bitwise_supported(value)!
	mut count := i64(0)
	mut first := -1
	for offset := 0; offset < length; {
		amount := if length - offset < 32 { length - offset } else { 32 }
		mut word := u64(0)
		for bit in 0 .. amount { if absolute.get_bit(u32(offset + bit)) { word |= u64(1) << bit } }
		if first < 0 && word != 0 {
			first = offset + bits.trailing_zeros_64(word)
			if op == .first_bit_set { return integer(first) }
		}
		count += bits.ones_count_64(word)
		offset += amount
	}
	if op == .first_bit_set { return integer(-1) }
	return integer(if x.signum < 0 { -count - first } else { count })
}

fn bitwise_call(op BitwiseOperation, args []Value) !Value {
	name := bitwise_native_descriptors[int(op)].name
	minimum, maximum := match op {
		.band, .bor, .bxor { 0, -1 }
		.bit_setp, .arithmetic_shift, .arithmetic_shift_left, .arithmetic_shift_right { 2, 2 }
		.select, .copy_bit, .bit_field, .reverse_bit_field { 3, 3 }
		.copy_bit_field, .rotate_bit_field { 4, 4 }
		else { 1, 1 }
	}
	check_arity(name, args.len, minimum, maximum)!
	for arg in args {
		if !is_exact_integer(arg) { return failure('${name} requires exact integers') }
	}
	if op in [.band, .bor, .bxor] {
		if args.len == 0 { return integer(if op == .band { -1 } else { 0 }) }
		mut result := args[0]
		for index in 1 .. args.len { result = bitwise_binary(op, result, args[index])! }
		return result
	}
	value := args[0]
	if op == .complement { return bitwise_complement(value) }
	if op in [.bit_count, .length, .first_bit_set] { return bitwise_stat(op, value) }
	if op == .select { return bitwise_select(value, args[1], args[2]) }
	if op == .bit_setp { return boolean(bitwise_bit(value, args[1])!) }
	if op in [.arithmetic_shift, .arithmetic_shift_left, .arithmetic_shift_right] {
		count := args[1]
		if op == .arithmetic_shift && exact_sign(count) < 0 {
			return bitwise_shift(value, numeric_negate(count)!, false)
		}
		return bitwise_shift(value, count, op != .arithmetic_shift_right)
	}
	if op == .copy_bit {
		bitwise_index(args[1])!
		if args[2].tag != .integer || args[2].whole() !in [i64(0), i64(1)] {
			return failure('${name} bit must be0 or1')
		}
		desired := args[2].whole() == 1
		if bitwise_bit(value, args[1])! == desired { return value }
		index := bitwise_bounded_index(args[1])!
		if index == arithmetic_max_bits {
			return failure('bitwise result exceeds supported bit range')
		}
		if index < 63 && value.tag == .integer {
			mask := u64(1) << index
			return integer(arithmetic_signed(if desired {
				u64(value.whole()) | mask
			} else {
				u64(value.whole()) & ~mask
			}))
		}
		mask := bitwise_shift(integer(1), integer(index), true)!
		return bitwise_select(mask, if desired { integer(-1) } else { integer(0) }, value)
	}
	bitwise_index(args[1])!
	bitwise_index(args[2])!
	if numeric_compare(args[1], args[2])! > 0 { return failure('${name} requires start<=end') }
	if op == .rotate_bit_field { bitwise_index(args[3])! }
	if eqv(args[1], args[2]) { return if op == .bit_field { integer(0) } else { value } }
	if op == .bit_field && exact_sign(value) == 0 { return value }
	start, end := bitwise_bounded_index(args[1])!, bitwise_bounded_index(args[2])!
	width := end - start
	if op == .bit_field { return bitwise_field(value, start, end) }
	if op == .copy_bit_field { return bitwise_copy_field(value, start, end, args[3]) }
	field := bitwise_field(value, start, end)!
	if op == .rotate_bit_field {
		count_value := integer_division(.remainder, args[3], integer(width))!
		count := int(count_value.whole())
		if count == 0 { return value }
		rotated := bitwise_binary(.bor, bitwise_shift(field, integer(count), true)!, bitwise_shift(field, integer(width - count), false)!)!
		return bitwise_copy_field(value, start, end, rotated)
	}
	if width <= 63 && field.tag == .integer {
		reversed := bits.reverse_64(u64(field.whole())) >> (64 - width)
		return bitwise_copy_field(value, start, end, integer(i64(reversed)))
	}
	input := big_integer_data(field)!
	mut bytes := []u8{len: width / 8 + int(width % 8 != 0)}
	for index in 0 .. width {
		if input.get_bit(u32(index)) {
			position := width - index - 1
			bytes[bytes.len - position / 8 - 1] |= u8(1) << (position % 8)
		}
	}
	result := bitwise_owned(big.integer_from_bytes(bytes))!
	return bitwise_copy_field(value, start, end, result)
}
