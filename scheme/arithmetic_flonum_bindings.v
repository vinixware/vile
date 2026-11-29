module scheme

const flonum_native_descriptors = [
	NativeDescriptor{'flonum?', arithmetic_flonum_flonump},
	NativeDescriptor{'real->flonum', arithmetic_flonum_real_to_flonum},
	NativeDescriptor{'fl=?', arithmetic_flonum_eq},
	NativeDescriptor{'fl<?', arithmetic_flonum_lt},
	NativeDescriptor{'fl<=?', arithmetic_flonum_le},
	NativeDescriptor{'fl>?', arithmetic_flonum_gt},
	NativeDescriptor{'fl>=?', arithmetic_flonum_ge},
	NativeDescriptor{'flinteger?', arithmetic_flonum_integerp},
	NativeDescriptor{'flzero?', arithmetic_flonum_zerop},
	NativeDescriptor{'flpositive?', arithmetic_flonum_positivep},
	NativeDescriptor{'flnegative?', arithmetic_flonum_negativep},
	NativeDescriptor{'flodd?', arithmetic_flonum_oddp},
	NativeDescriptor{'fleven?', arithmetic_flonum_evenp},
	NativeDescriptor{'flfinite?', arithmetic_flonum_finitep},
	NativeDescriptor{'flinfinite?', arithmetic_flonum_infinitep},
	NativeDescriptor{'flnan?', arithmetic_flonum_nanp},
	NativeDescriptor{'flmax', arithmetic_flonum_max},
	NativeDescriptor{'flmin', arithmetic_flonum_min},
	NativeDescriptor{'fl+', arithmetic_flonum_add},
	NativeDescriptor{'fl*', arithmetic_flonum_multiply},
	NativeDescriptor{'fl-', arithmetic_flonum_subtract},
	NativeDescriptor{'fl/', arithmetic_flonum_divide},
	NativeDescriptor{'flabs', arithmetic_flonum_abs},
	NativeDescriptor{'fldiv-and-mod', arithmetic_flonum_div_and_mod},
	NativeDescriptor{'fldiv', arithmetic_flonum_div},
	NativeDescriptor{'flmod', arithmetic_flonum_mod},
	NativeDescriptor{'fldiv0-and-mod0', arithmetic_flonum_div0_and_mod0},
	NativeDescriptor{'fldiv0', arithmetic_flonum_div0},
	NativeDescriptor{'flmod0', arithmetic_flonum_mod0},
	NativeDescriptor{'flnumerator', arithmetic_flonum_numerator},
	NativeDescriptor{'fldenominator', arithmetic_flonum_denominator},
	NativeDescriptor{'flfloor', arithmetic_flonum_floor},
	NativeDescriptor{'flceiling', arithmetic_flonum_ceiling},
	NativeDescriptor{'fltruncate', arithmetic_flonum_truncate},
	NativeDescriptor{'flround', arithmetic_flonum_round},
	NativeDescriptor{'flexp', arithmetic_flonum_exp},
	NativeDescriptor{'fllog', arithmetic_flonum_log},
	NativeDescriptor{'flsin', arithmetic_flonum_sin},
	NativeDescriptor{'flcos', arithmetic_flonum_cos},
	NativeDescriptor{'fltan', arithmetic_flonum_tan},
	NativeDescriptor{'flasin', arithmetic_flonum_asin},
	NativeDescriptor{'flacos', arithmetic_flonum_acos},
	NativeDescriptor{'flatan', arithmetic_flonum_atan},
	NativeDescriptor{'flsqrt', arithmetic_flonum_sqrt},
	NativeDescriptor{'flexpt', arithmetic_flonum_expt},
	NativeDescriptor{'fixnum->flonum', arithmetic_flonum_fixnum_to_flonum},
]!

enum FlonumOperation {
	flonump
	real_to_flonum
	eq
	lt
	le
	gt
	ge
	integerp
	zerop
	positivep
	negativep
	oddp
	evenp
	finitep
	infinitep
	nanp
	max
	min
	add
	multiply
	subtract
	divide
	abs
	div_and_mod
	div
	mod
	div0_and_mod0
	div0
	mod0
	numerator
	denominator
	floor
	ceiling
	truncate
	round
	exp
	log
	sin
	cos
	tan
	asin
	acos
	atan
	sqrt
	expt
	fixnum_to_flonum
}

fn arithmetic_flonum_flonump(mut _vm VM, args []Value) !Value { return flonum_call(.flonump, args) }

fn arithmetic_flonum_real_to_flonum(mut _vm VM, args []Value) !Value {
	return flonum_call(.real_to_flonum, args)
}

fn arithmetic_flonum_eq(mut _vm VM, args []Value) !Value { return flonum_call(.eq, args) }

fn arithmetic_flonum_lt(mut _vm VM, args []Value) !Value { return flonum_call(.lt, args) }

fn arithmetic_flonum_le(mut _vm VM, args []Value) !Value { return flonum_call(.le, args) }

fn arithmetic_flonum_gt(mut _vm VM, args []Value) !Value { return flonum_call(.gt, args) }

fn arithmetic_flonum_ge(mut _vm VM, args []Value) !Value { return flonum_call(.ge, args) }

fn arithmetic_flonum_integerp(mut _vm VM, args []Value) !Value {
	return flonum_call(.integerp, args)
}

fn arithmetic_flonum_zerop(mut _vm VM, args []Value) !Value { return flonum_call(.zerop, args) }

fn arithmetic_flonum_positivep(mut _vm VM, args []Value) !Value {
	return flonum_call(.positivep, args)
}

fn arithmetic_flonum_negativep(mut _vm VM, args []Value) !Value {
	return flonum_call(.negativep, args)
}

fn arithmetic_flonum_oddp(mut _vm VM, args []Value) !Value { return flonum_call(.oddp, args) }

fn arithmetic_flonum_evenp(mut _vm VM, args []Value) !Value { return flonum_call(.evenp, args) }

fn arithmetic_flonum_finitep(mut _vm VM, args []Value) !Value { return flonum_call(.finitep, args) }

fn arithmetic_flonum_infinitep(mut _vm VM, args []Value) !Value {
	return flonum_call(.infinitep, args)
}

fn arithmetic_flonum_nanp(mut _vm VM, args []Value) !Value { return flonum_call(.nanp, args) }

fn arithmetic_flonum_max(mut _vm VM, args []Value) !Value { return flonum_call(.max, args) }

fn arithmetic_flonum_min(mut _vm VM, args []Value) !Value { return flonum_call(.min, args) }

fn arithmetic_flonum_add(mut _vm VM, args []Value) !Value { return flonum_call(.add, args) }

fn arithmetic_flonum_multiply(mut _vm VM, args []Value) !Value {
	return flonum_call(.multiply, args)
}

fn arithmetic_flonum_subtract(mut _vm VM, args []Value) !Value {
	return flonum_call(.subtract, args)
}

fn arithmetic_flonum_divide(mut _vm VM, args []Value) !Value { return flonum_call(.divide, args) }

fn arithmetic_flonum_abs(mut _vm VM, args []Value) !Value { return flonum_call(.abs, args) }

fn arithmetic_flonum_div_and_mod(mut _vm VM, args []Value) !Value {
	return flonum_call(.div_and_mod, args)
}

fn arithmetic_flonum_div(mut _vm VM, args []Value) !Value { return flonum_call(.div, args) }

fn arithmetic_flonum_mod(mut _vm VM, args []Value) !Value { return flonum_call(.mod, args) }

fn arithmetic_flonum_div0_and_mod0(mut _vm VM, args []Value) !Value {
	return flonum_call(.div0_and_mod0, args)
}

fn arithmetic_flonum_div0(mut _vm VM, args []Value) !Value { return flonum_call(.div0, args) }

fn arithmetic_flonum_mod0(mut _vm VM, args []Value) !Value { return flonum_call(.mod0, args) }

fn arithmetic_flonum_numerator(mut _vm VM, args []Value) !Value {
	return flonum_call(.numerator, args)
}

fn arithmetic_flonum_denominator(mut _vm VM, args []Value) !Value {
	return flonum_call(.denominator, args)
}

fn arithmetic_flonum_floor(mut _vm VM, args []Value) !Value { return flonum_call(.floor, args) }

fn arithmetic_flonum_ceiling(mut _vm VM, args []Value) !Value { return flonum_call(.ceiling, args) }

fn arithmetic_flonum_truncate(mut _vm VM, args []Value) !Value {
	return flonum_call(.truncate, args)
}

fn arithmetic_flonum_round(mut _vm VM, args []Value) !Value { return flonum_call(.round, args) }

fn arithmetic_flonum_exp(mut _vm VM, args []Value) !Value { return flonum_call(.exp, args) }

fn arithmetic_flonum_log(mut _vm VM, args []Value) !Value { return flonum_call(.log, args) }

fn arithmetic_flonum_sin(mut _vm VM, args []Value) !Value { return flonum_call(.sin, args) }

fn arithmetic_flonum_cos(mut _vm VM, args []Value) !Value { return flonum_call(.cos, args) }

fn arithmetic_flonum_tan(mut _vm VM, args []Value) !Value { return flonum_call(.tan, args) }

fn arithmetic_flonum_asin(mut _vm VM, args []Value) !Value { return flonum_call(.asin, args) }

fn arithmetic_flonum_acos(mut _vm VM, args []Value) !Value { return flonum_call(.acos, args) }

fn arithmetic_flonum_atan(mut _vm VM, args []Value) !Value { return flonum_call(.atan, args) }

fn arithmetic_flonum_sqrt(mut _vm VM, args []Value) !Value { return flonum_call(.sqrt, args) }

fn arithmetic_flonum_expt(mut _vm VM, args []Value) !Value { return flonum_call(.expt, args) }

fn arithmetic_flonum_fixnum_to_flonum(mut _vm VM, args []Value) !Value {
	return flonum_call(.fixnum_to_flonum, args)
}
