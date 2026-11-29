module scheme

const bitwise_native_descriptors = [
	NativeDescriptor{'bitwise-not', arithmetic_bitwise_complement},
	NativeDescriptor{'bitwise-and', arithmetic_bitwise_band},
	NativeDescriptor{'bitwise-ior', arithmetic_bitwise_bor},
	NativeDescriptor{'bitwise-xor', arithmetic_bitwise_bxor},
	NativeDescriptor{'bitwise-if', arithmetic_bitwise_select},
	NativeDescriptor{'bitwise-bit-count', arithmetic_bitwise_bit_count},
	NativeDescriptor{'bitwise-length', arithmetic_bitwise_length},
	NativeDescriptor{'bitwise-first-bit-set', arithmetic_bitwise_first_bit_set},
	NativeDescriptor{'bitwise-bit-set?', arithmetic_bitwise_bit_setp},
	NativeDescriptor{'bitwise-copy-bit', arithmetic_bitwise_copy_bit},
	NativeDescriptor{'bitwise-bit-field', arithmetic_bitwise_bit_field},
	NativeDescriptor{'bitwise-copy-bit-field', arithmetic_bitwise_copy_bit_field},
	NativeDescriptor{'bitwise-arithmetic-shift', arithmetic_bitwise_arithmetic_shift},
	NativeDescriptor{'bitwise-arithmetic-shift-left', arithmetic_bitwise_arithmetic_shift_left},
	NativeDescriptor{'bitwise-arithmetic-shift-right', arithmetic_bitwise_arithmetic_shift_right},
	NativeDescriptor{'bitwise-rotate-bit-field', arithmetic_bitwise_rotate_bit_field},
	NativeDescriptor{'bitwise-reverse-bit-field', arithmetic_bitwise_reverse_bit_field},
]!

enum BitwiseOperation {
	complement
	band
	bor
	bxor
	select
	bit_count
	length
	first_bit_set
	bit_setp
	copy_bit
	bit_field
	copy_bit_field
	arithmetic_shift
	arithmetic_shift_left
	arithmetic_shift_right
	rotate_bit_field
	reverse_bit_field
}

fn arithmetic_bitwise_complement(mut _vm VM, args []Value) !Value {
	return bitwise_call(.complement, args)
}

fn arithmetic_bitwise_band(mut _vm VM, args []Value) !Value { return bitwise_call(.band, args) }

fn arithmetic_bitwise_bor(mut _vm VM, args []Value) !Value { return bitwise_call(.bor, args) }

fn arithmetic_bitwise_bxor(mut _vm VM, args []Value) !Value { return bitwise_call(.bxor, args) }

fn arithmetic_bitwise_select(mut _vm VM, args []Value) !Value { return bitwise_call(.select, args) }

fn arithmetic_bitwise_bit_count(mut _vm VM, args []Value) !Value {
	return bitwise_call(.bit_count, args)
}

fn arithmetic_bitwise_length(mut _vm VM, args []Value) !Value { return bitwise_call(.length, args) }

fn arithmetic_bitwise_first_bit_set(mut _vm VM, args []Value) !Value {
	return bitwise_call(.first_bit_set, args)
}

fn arithmetic_bitwise_bit_setp(mut _vm VM, args []Value) !Value {
	return bitwise_call(.bit_setp, args)
}

fn arithmetic_bitwise_copy_bit(mut _vm VM, args []Value) !Value {
	return bitwise_call(.copy_bit, args)
}

fn arithmetic_bitwise_bit_field(mut _vm VM, args []Value) !Value {
	return bitwise_call(.bit_field, args)
}

fn arithmetic_bitwise_copy_bit_field(mut _vm VM, args []Value) !Value {
	return bitwise_call(.copy_bit_field, args)
}

fn arithmetic_bitwise_arithmetic_shift(mut _vm VM, args []Value) !Value {
	return bitwise_call(.arithmetic_shift, args)
}

fn arithmetic_bitwise_arithmetic_shift_left(mut _vm VM, args []Value) !Value {
	return bitwise_call(.arithmetic_shift_left, args)
}

fn arithmetic_bitwise_arithmetic_shift_right(mut _vm VM, args []Value) !Value {
	return bitwise_call(.arithmetic_shift_right, args)
}

fn arithmetic_bitwise_rotate_bit_field(mut _vm VM, args []Value) !Value {
	return bitwise_call(.rotate_bit_field, args)
}

fn arithmetic_bitwise_reverse_bit_field(mut _vm VM, args []Value) !Value {
	return bitwise_call(.reverse_bit_field, args)
}
