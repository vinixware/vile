module scheme

const fixnum_native_descriptors = [
	NativeDescriptor{'fixnum?', arithmetic_fixnum_fixnump},
	NativeDescriptor{'fixnum-width', arithmetic_fixnum_fixnum_width},
	NativeDescriptor{'least-fixnum', arithmetic_fixnum_least_fixnum},
	NativeDescriptor{'greatest-fixnum', arithmetic_fixnum_greatest_fixnum},
	NativeDescriptor{'fx=?', arithmetic_fixnum_eq},
	NativeDescriptor{'fx>?', arithmetic_fixnum_gt},
	NativeDescriptor{'fx<?', arithmetic_fixnum_lt},
	NativeDescriptor{'fx>=?', arithmetic_fixnum_ge},
	NativeDescriptor{'fx<=?', arithmetic_fixnum_le},
	NativeDescriptor{'fxzero?', arithmetic_fixnum_zerop},
	NativeDescriptor{'fxpositive?', arithmetic_fixnum_positivep},
	NativeDescriptor{'fxnegative?', arithmetic_fixnum_negativep},
	NativeDescriptor{'fxodd?', arithmetic_fixnum_oddp},
	NativeDescriptor{'fxeven?', arithmetic_fixnum_evenp},
	NativeDescriptor{'fxmax', arithmetic_fixnum_max},
	NativeDescriptor{'fxmin', arithmetic_fixnum_min},
	NativeDescriptor{'fx+', arithmetic_fixnum_add},
	NativeDescriptor{'fx*', arithmetic_fixnum_multiply},
	NativeDescriptor{'fx-', arithmetic_fixnum_subtract},
	NativeDescriptor{'fxdiv-and-mod', arithmetic_fixnum_div_and_mod},
	NativeDescriptor{'fxdiv', arithmetic_fixnum_div},
	NativeDescriptor{'fxmod', arithmetic_fixnum_mod},
	NativeDescriptor{'fxdiv0-and-mod0', arithmetic_fixnum_div0_and_mod0},
	NativeDescriptor{'fxdiv0', arithmetic_fixnum_div0},
	NativeDescriptor{'fxmod0', arithmetic_fixnum_mod0},
	NativeDescriptor{'fx+/carry', arithmetic_fixnum_add_carry},
	NativeDescriptor{'fx-/carry', arithmetic_fixnum_subtract_carry},
	NativeDescriptor{'fx*/carry', arithmetic_fixnum_multiply_carry},
	NativeDescriptor{'fxnot', arithmetic_fixnum_complement},
	NativeDescriptor{'fxand', arithmetic_fixnum_band},
	NativeDescriptor{'fxior', arithmetic_fixnum_bor},
	NativeDescriptor{'fxxor', arithmetic_fixnum_bxor},
	NativeDescriptor{'fxif', arithmetic_fixnum_select},
	NativeDescriptor{'fxbit-count', arithmetic_fixnum_bit_count},
	NativeDescriptor{'fxlength', arithmetic_fixnum_length},
	NativeDescriptor{'fxfirst-bit-set', arithmetic_fixnum_first_bit_set},
	NativeDescriptor{'fxbit-set?', arithmetic_fixnum_bit_setp},
	NativeDescriptor{'fxcopy-bit', arithmetic_fixnum_copy_bit},
	NativeDescriptor{'fxbit-field', arithmetic_fixnum_bit_field},
	NativeDescriptor{'fxcopy-bit-field', arithmetic_fixnum_copy_bit_field},
	NativeDescriptor{'fxarithmetic-shift', arithmetic_fixnum_arithmetic_shift},
	NativeDescriptor{'fxarithmetic-shift-left', arithmetic_fixnum_arithmetic_shift_left},
	NativeDescriptor{'fxarithmetic-shift-right', arithmetic_fixnum_arithmetic_shift_right},
	NativeDescriptor{'fxrotate-bit-field', arithmetic_fixnum_rotate_bit_field},
	NativeDescriptor{'fxreverse-bit-field', arithmetic_fixnum_reverse_bit_field},
]!

enum FixnumOperation {
	fixnump
	fixnum_width
	least_fixnum
	greatest_fixnum
	eq
	gt
	lt
	ge
	le
	zerop
	positivep
	negativep
	oddp
	evenp
	max
	min
	add
	multiply
	subtract
	div_and_mod
	div
	mod
	div0_and_mod0
	div0
	mod0
	add_carry
	subtract_carry
	multiply_carry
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

fn arithmetic_fixnum_fixnump(mut _vm VM, args []Value) !Value { return fixnum_call(.fixnump, args) }

fn arithmetic_fixnum_fixnum_width(mut _vm VM, args []Value) !Value {
	return fixnum_call(.fixnum_width, args)
}

fn arithmetic_fixnum_least_fixnum(mut _vm VM, args []Value) !Value {
	return fixnum_call(.least_fixnum, args)
}

fn arithmetic_fixnum_greatest_fixnum(mut _vm VM, args []Value) !Value {
	return fixnum_call(.greatest_fixnum, args)
}

fn arithmetic_fixnum_eq(mut _vm VM, args []Value) !Value { return fixnum_call(.eq, args) }

fn arithmetic_fixnum_gt(mut _vm VM, args []Value) !Value { return fixnum_call(.gt, args) }

fn arithmetic_fixnum_lt(mut _vm VM, args []Value) !Value { return fixnum_call(.lt, args) }

fn arithmetic_fixnum_ge(mut _vm VM, args []Value) !Value { return fixnum_call(.ge, args) }

fn arithmetic_fixnum_le(mut _vm VM, args []Value) !Value { return fixnum_call(.le, args) }

fn arithmetic_fixnum_zerop(mut _vm VM, args []Value) !Value { return fixnum_call(.zerop, args) }

fn arithmetic_fixnum_positivep(mut _vm VM, args []Value) !Value {
	return fixnum_call(.positivep, args)
}

fn arithmetic_fixnum_negativep(mut _vm VM, args []Value) !Value {
	return fixnum_call(.negativep, args)
}

fn arithmetic_fixnum_oddp(mut _vm VM, args []Value) !Value { return fixnum_call(.oddp, args) }

fn arithmetic_fixnum_evenp(mut _vm VM, args []Value) !Value { return fixnum_call(.evenp, args) }

fn arithmetic_fixnum_max(mut _vm VM, args []Value) !Value { return fixnum_call(.max, args) }

fn arithmetic_fixnum_min(mut _vm VM, args []Value) !Value { return fixnum_call(.min, args) }

fn arithmetic_fixnum_add(mut _vm VM, args []Value) !Value { return fixnum_call(.add, args) }

fn arithmetic_fixnum_multiply(mut _vm VM, args []Value) !Value {
	return fixnum_call(.multiply, args)
}

fn arithmetic_fixnum_subtract(mut _vm VM, args []Value) !Value {
	return fixnum_call(.subtract, args)
}

fn arithmetic_fixnum_div_and_mod(mut _vm VM, args []Value) !Value {
	return fixnum_call(.div_and_mod, args)
}

fn arithmetic_fixnum_div(mut _vm VM, args []Value) !Value { return fixnum_call(.div, args) }

fn arithmetic_fixnum_mod(mut _vm VM, args []Value) !Value { return fixnum_call(.mod, args) }

fn arithmetic_fixnum_div0_and_mod0(mut _vm VM, args []Value) !Value {
	return fixnum_call(.div0_and_mod0, args)
}

fn arithmetic_fixnum_div0(mut _vm VM, args []Value) !Value { return fixnum_call(.div0, args) }

fn arithmetic_fixnum_mod0(mut _vm VM, args []Value) !Value { return fixnum_call(.mod0, args) }

fn arithmetic_fixnum_add_carry(mut _vm VM, args []Value) !Value {
	return fixnum_call(.add_carry, args)
}

fn arithmetic_fixnum_subtract_carry(mut _vm VM, args []Value) !Value {
	return fixnum_call(.subtract_carry, args)
}

fn arithmetic_fixnum_multiply_carry(mut _vm VM, args []Value) !Value {
	return fixnum_call(.multiply_carry, args)
}

fn arithmetic_fixnum_complement(mut _vm VM, args []Value) !Value {
	return fixnum_call(.complement, args)
}

fn arithmetic_fixnum_band(mut _vm VM, args []Value) !Value { return fixnum_call(.band, args) }

fn arithmetic_fixnum_bor(mut _vm VM, args []Value) !Value { return fixnum_call(.bor, args) }

fn arithmetic_fixnum_bxor(mut _vm VM, args []Value) !Value { return fixnum_call(.bxor, args) }

fn arithmetic_fixnum_select(mut _vm VM, args []Value) !Value { return fixnum_call(.select, args) }

fn arithmetic_fixnum_bit_count(mut _vm VM, args []Value) !Value {
	return fixnum_call(.bit_count, args)
}

fn arithmetic_fixnum_length(mut _vm VM, args []Value) !Value { return fixnum_call(.length, args) }

fn arithmetic_fixnum_first_bit_set(mut _vm VM, args []Value) !Value {
	return fixnum_call(.first_bit_set, args)
}

fn arithmetic_fixnum_bit_setp(mut _vm VM, args []Value) !Value {
	return fixnum_call(.bit_setp, args)
}

fn arithmetic_fixnum_copy_bit(mut _vm VM, args []Value) !Value {
	return fixnum_call(.copy_bit, args)
}

fn arithmetic_fixnum_bit_field(mut _vm VM, args []Value) !Value {
	return fixnum_call(.bit_field, args)
}

fn arithmetic_fixnum_copy_bit_field(mut _vm VM, args []Value) !Value {
	return fixnum_call(.copy_bit_field, args)
}

fn arithmetic_fixnum_arithmetic_shift(mut _vm VM, args []Value) !Value {
	return fixnum_call(.arithmetic_shift, args)
}

fn arithmetic_fixnum_arithmetic_shift_left(mut _vm VM, args []Value) !Value {
	return fixnum_call(.arithmetic_shift_left, args)
}

fn arithmetic_fixnum_arithmetic_shift_right(mut _vm VM, args []Value) !Value {
	return fixnum_call(.arithmetic_shift_right, args)
}

fn arithmetic_fixnum_rotate_bit_field(mut _vm VM, args []Value) !Value {
	return fixnum_call(.rotate_bit_field, args)
}

fn arithmetic_fixnum_reverse_bit_field(mut _vm VM, args []Value) !Value {
	return fixnum_call(.reverse_bit_field, args)
}
